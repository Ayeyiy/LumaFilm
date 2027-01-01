import CoreImage
import Metal
import UIKit
import UniformTypeIdentifiers

/// Output formats offered by the export sheet and the camera's save pipeline.
enum ExportFormat: String, CaseIterable, Identifiable {
    case jpeg
    case heic
    case png

    var id: String { rawValue }

    var label: String {
        switch self {
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .png: return "PNG"
        }
    }

    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .png: return .png
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .png: return "png"
        }
    }

    var supportsQuality: Bool { self != .png }

    /// Human readable note about what this format / quality level means.
    var qualityNote: String {
        switch self {
        case .jpeg:
            return L("JPEG · quality 1.0 最高保真（JPEG 编码本身仍是有损压缩）",
                     "JPEG · quality 1.0, highest fidelity (the JPEG codec itself is still lossy)")
        case .heic:
            return L("HEIC · 小体积高效压缩", "HEIC · small files, efficient compression")
        case .png:
            return L("PNG · 真正无损（文件较大）", "PNG · truly lossless (larger files)")
        }
    }
}

/// A fully rendered still, ready to encode.
struct RenderedPhoto {
    let image: UIImage
    let cgImage: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
}

/// Shared Core Image renderer. Metal-backed `CIContext`s (one per colour space:
/// sRGB / Display P3) are reused for the editor preview, LUT thumbnails, exports
/// and saved camera photos; work is serialised on a dedicated queue so the UI
/// stays responsive.
final class RenderService {
    static let shared = RenderService()

    private let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    private let contextLock = NSLock()
    private var contexts: [String: CIContext] = [:]
    private let queue = DispatchQueue(label: "com.lumafilm.render", qos: .userInitiated)

    init() {}

    /// Colour spaces for the current "色彩空间" setting, resolved once per call
    /// so one render never mixes two settings.
    var spaces: ResolvedColorSpaces { ColorSpaceResolver.current }

    /// Diagnostic: runs known grey values through the real pipeline and reads
    /// all RGB channels at 0%, 50% and 100% LUT strength. This separates a
    /// missing cube / ineffective strength from a preview-only GPU issue.
    static let pipelineSelfTestSummary: String = {
        let levels: [UInt8] = [64, 128, 192]
        var pixels: [UInt8] = []
        for v in levels { pixels.append(contentsOf: [v, v, v, 255]) }
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cg = CGImage(
                width: 3, height: 1,
                bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12,
                space: sRGB,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else {
            return "—"
        }
        let input = CIImage(cgImage: cg)
        let context = RenderService.shared.context(for: ColorSpaceResolver.resolve(.sRGB))
        func read(_ image: CIImage) -> String {
            let extent = image.extent.integral
            guard extent.width >= 3,
                  let out = context.createCGImage(image, from: extent, format: .RGBA8, colorSpace: sRGB) else {
                return "—"
            }
            // Re-draw into an explicit RGBX buffer: the CGImage from Core Image
            // does not promise RGBA byte order or tightly packed rows.
            var bytes = [UInt8](repeating: 0, count: 12)
            let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress,
                      let ctx = CGContext(
                        data: base, width: 3, height: 1, bitsPerComponent: 8, bytesPerRow: 12,
                        space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                      ) else { return false }
                ctx.draw(out, in: CGRect(x: 0, y: 0, width: 3, height: 1))
                return true
            }
            guard drawn else { return "—" }
            return (0..<3).map { index in
                let offset = index * 4
                return "\(bytes[offset]),\(bytes[offset + 1]),\(bytes[offset + 2])"
            }.joined(separator: " / ")
        }
        let plain = RenderPipeline.process(input, settings: .neutral, cubes: ResolvedCubes())
        var results = ["原片 \(read(plain))"]
        var probe = LookSettings.neutral
        probe.primaryLookID = "portra400"
        let probeCubes = LUTLibrary.shared.resolve(probe)
        if let cube = probeCubes.cube(for: "portra400") {
            let samples = [64, 128, 192].map { value -> String in
                let x = Float(value) / 255
                let mapped = cube.sample(r: x, g: x, b: x)
                return "\(Int((mapped.x * 255).rounded()))"
            }.joined(separator: "·")
            results.append("cube=\(cube.size)³ 表红值 \(samples)")
        } else {
            results.append("cube=未解析（\(LUTLibrary.shared.lastCubeLoadDiagnostic)）")
        }
        for strength in [0.0, 0.5, 1.0] {
            var look = LookSettings.neutral
            look.primaryLookID = "portra400"
            look.primaryIntensity = strength
            // Cancel the look's -0.9 EV LUT trim for 50 % / 100 % so the
            // readback stays 101·193·214; 0 % must stay the untouched input.
            look.exposure = strength > 0.001 ? -LookSettings.filmExposureBias : 0
            let cubes = LUTLibrary.shared.resolve(look)
            let graded = RenderPipeline.process(input, settings: look, cubes: cubes)
            results.append("\(Int(strength * 100))% \(read(graded))")
        }
        return results.joined(separator: " · ")
    }()

    /// Output colour space (sRGB or Display P3) used to encode CGImages / exports.
    var colorSpace: CGColorSpace { spaces.output }

    /// Context for the active colour space (cached per sRGB / Display P3).
    var context: CIContext { context(for: spaces) }

    /// sRGB-encoded output context (extended-linear working space). Used by
    /// the CPU LUT step to materialise the pre-LUT graph as sRGB bytes.
    var srgbContext: CIContext { context(for: ColorSpaceResolver.resolve(.sRGB)) }

    func context(for spaces: ResolvedColorSpaces) -> CIContext {
        let key = spaces.isWideGamut ? "p3" : "srgb"
        contextLock.lock()
        defer { contextLock.unlock() }
        if let existing = contexts[key] { return existing }
        let created = RenderService.makeContext(device: device, output: spaces.output)
        contexts[key] = created
        return created
    }

    /// Builds a Core Image context whose working space is Core Image's standard
    /// **extended linear sRGB** (`ColorSpaceResolver.workingSpace`) and whose
    /// output is encoded to `output` (sRGB or Display P3, or the active
    /// colour-space setting when `nil`). Film LUTs never go through Core
    /// Image's colour management — `CPUColorLUT` evaluates them on sRGB bytes.
    static func makeContext(
        device: MTLDevice?,
        output: CGColorSpace? = nil
    ) -> CIContext {
        let resolved = ColorSpaceResolver.current
        let options: [CIContextOption: Any] = [
            .workingColorSpace: ColorSpaceResolver.workingSpace,
            .outputColorSpace: output ?? resolved.output,
        ]
        if let device {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }

    /// Dedicated linear-light context used to bring RAW decoder output
    /// (scene-referred linear values) to display-referred sRGB through the
    /// standard linear → sRGB output encode.
    private static let rawDisplayContext: CIContext = {
        var options: [CIContextOption: Any] = [:]
        if let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) {
            options[.workingColorSpace] = linear
        }
        if let sRGB = CGColorSpace(name: CGColorSpace.sRGB) {
            options[.outputColorSpace] = sRGB
        }
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    /// Dedicated linear-light context for `HDRFusion`, whose fuse kernel is
    /// written against linear scene radiance (`-2 EV × 4`, `+2 EV × 0.25`).
    private let hdrContext: CIContext = {
        var options: [CIContextOption: Any] = [:]
        if let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) {
            options[.workingColorSpace] = linear
        }
        if let sRGB = CGColorSpace(name: CGColorSpace.sRGB) {
            options[.outputColorSpace] = sRGB
        }
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    // MARK: - Synchronous rendering (call from a background queue)

    func renderPreviewImage(
        _ source: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        maxDimension: CGFloat
    ) -> UIImage? {
        let output = RenderPipeline.processPreview(source, settings: settings, cubes: cubes, maxDimension: maxDimension)
        return makeUIImage(from: output)
    }

    /// Renders a still through the full pipeline, optionally bounding the long edge.
    func renderPhoto(
        _ source: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        maxDimension: CGFloat? = nil
    ) -> RenderedPhoto? {
        var input = RenderPipeline.normalize(source)
        let longest = max(input.extent.width, input.extent.height)
        if let maxDimension, longest > maxDimension, longest > 0 {
            let scale = maxDimension / longest
            input = input.applyingFilter("CILanczosScaleTransform", parameters: [
                "inputScale": scale,
                "inputAspectRatio": 1.0,
            ])
        }
        let output = RenderPipeline.process(input, settings: settings, cubes: cubes)
        let extent = output.extent.integral
        let active = spaces
        guard extent.width >= 1, extent.height >= 1,
              let cgImage = context(for: active).createCGImage(output, from: extent, format: .RGBA8, colorSpace: active.output) else {
            return nil
        }
        return RenderedPhoto(image: UIImage(cgImage: cgImage), cgImage: cgImage,
                             pixelWidth: cgImage.width, pixelHeight: cgImage.height)
    }

    func makeUIImage(from output: CIImage) -> UIImage? {
        let extent = output.extent.integral
        let active = spaces
        guard extent.width >= 1, extent.height >= 1,
              let cgImage = context(for: active).createCGImage(output, from: extent, format: .RGBA8, colorSpace: active.output) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    // MARK: - Async wrappers

    func previewImage(
        _ source: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        maxDimension: CGFloat
    ) async -> UIImage? {
        await withCheckedContinuation { continuation in
            queue.async {
                let image = self.renderPreviewImage(source, settings: settings, cubes: cubes, maxDimension: maxDimension)
                continuation.resume(returning: image)
            }
        }
    }

    func photo(
        _ source: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        maxDimension: CGFloat?
    ) async -> RenderedPhoto? {
        await withCheckedContinuation { continuation in
            queue.async {
                let photo = self.renderPhoto(source, settings: settings, cubes: cubes, maxDimension: maxDimension)
                continuation.resume(returning: photo)
            }
        }
    }

    /// Fuses a three-frame exposure bracket (-2 / 0 / +2 EV) into one HDR
    /// image. Decoding, registration and the fuse kernel run on the render
    /// queue so the shutter stays responsive.
    func fuseHDR(_ frames: [Data]) async -> HDRFusionResult? {
        await withCheckedContinuation { continuation in
            queue.async {
                // Fuse in extended linear light (the kernel's domain), then
                // encode the result to sRGB so it enters the gamma-encoded
                // sRGB working space of the main pipeline as display-referred
                // pixels (tagged sRGB via the CGImage).
                guard let result = HDRFusion.fuse(frames, context: self.hdrContext) else {
                    continuation.resume(returning: nil)
                    return
                }
                let extent = result.image.extent.integral
                let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? ColorSpaceResolver.workingSpace
                guard extent.width >= 1, extent.height >= 1,
                      let cg = self.hdrContext.createCGImage(result.image, from: extent, format: .RGBA8, colorSpace: sRGB) else {
                    continuation.resume(returning: nil)
                    return
                }
                let encoded = HDRFusionResult(image: CIImage(cgImage: cg), baseFrameIndex: result.baseFrameIndex)
                continuation.resume(returning: encoded)
            }
        }
    }

    /// Decodes JPEG / HEIC / PNG / TIFF data, or develops a RAW / Apple ProRAW DNG.
    ///
    /// RAW files honour the "RAW 解码器" setting: `CIRAWFilter` (Apple's system
    /// RAW engine, applies the DNG's embedded baseline look) and/or the vendored
    /// LibRaw bridge. Whichever engine is preferred, the other is used as a
    /// fallback so a file LibRaw can't parse (or a ProRAW variant) still opens.
    /// The result is always upright and normalised to a zero origin.
    static func decode(data: Data) -> CIImage? {
        let uti = PhotoExporter.imageUTI(of: data)
        if isRAWType(uti) {
            let image: CIImage?
            switch RawDecoderMode.current {
            case .libraw:
                image = decodeWithLibRaw(data) ?? decodeWithAppleRAW(data, uti: uti)
            case .apple, .auto:
                image = decodeWithAppleRAW(data, uti: uti) ?? decodeWithLibRaw(data)
            }
            return image.map(RenderPipeline.normalize)
        }
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        return RenderPipeline.normalize(image)
    }

    /// Apple Core Image RAW decoder (`CIRAWFilter`).
    ///
    /// `CIRAWFilter.outputImage` is **scene-referred linear light** (scene
    /// highlights can exceed 1.0), while the film pipeline runs on
    /// gamma-encoded sRGB values. The linear RAW output is therefore encoded to
    /// a display-referred sRGB image through a dedicated linear-light context
    /// before it enters the pipeline. Without this step linear values would be
    /// interpreted as already sRGB-encoded — a very dark, red-shifted photo.
    ///
    /// All other tone parameters (`boostAmount`, `localToneMapAmount`,
    /// `exposure`) are left at the system defaults so that the decoded base
    /// matches what the Photos app shows — including at strength 0 %, where
    /// the render must equal the normal original photo.
    static func decodeWithAppleRAW(_ data: Data, uti: String?) -> CIImage? {
        guard let filter = CIRAWFilter(imageData: data, identifierHint: uti) else { return nil }
        filter.isDraftModeEnabled = false
        guard let raw = filter.outputImage else { return nil }
        let extent = raw.extent.integral
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? ColorSpaceResolver.workingSpace
        guard extent.width >= 1, extent.height >= 1,
              let cg = rawDisplayContext.createCGImage(raw, from: extent, format: .RGBA8, colorSpace: sRGB) else {
            return raw
        }
        return CIImage(cgImage: cg)
    }

    /// LibRaw 0.21.4 decoder (vendored C++ sources behind `LibRawBridge`).
    /// Outputs a 16-bit sRGB image which Core Image converts into the active
    /// working space.
    ///
    /// The capture extension ships without the LibRaw C++ sources (to keep the
    /// appex small); ProRAW / DNG there always goes through Apple's
    /// `CIRAWFilter`, which handles Apple ProRAW natively.
    static func decodeWithLibRaw(_ data: Data) -> CIImage? {
#if CAPTURE_EXTENSION
        return nil
#else
        guard let image = try? LibRawBridge.decode(data), let ciImage = CIImage(image: image) else { return nil }
        return ciImage
#endif
    }

    /// UTIs that Core Image's RAW decoder should handle (DNG, Apple ProRAW, camera RAW).
    static func isRAWType(_ uti: String?) -> Bool {
        guard let uti else { return false }
        if uti == "com.adobe.digital-negative" || uti == "public.dng"
            || uti == "public.camera-raw-image" || uti == "public.raw-image" {
            return true
        }
        return uti.hasSuffix("-raw-image") || uti.hasSuffix(".raw-image")
    }

    static func decode(contentsOf url: URL) -> CIImage? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        return decode(data: data)
    }
}
