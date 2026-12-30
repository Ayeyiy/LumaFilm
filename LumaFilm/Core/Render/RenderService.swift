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

/// Shared Core Image renderer. One Metal-backed `CIContext` is reused for the
/// editor preview, LUT thumbnails, exports and saved camera photos; work is
/// serialised on a dedicated queue so the UI stays responsive.
final class RenderService {
    static let shared = RenderService()

    let colorSpace: CGColorSpace
    private let context: CIContext
    private let queue = DispatchQueue(label: "com.lumafilm.render", qos: .userInitiated)

    init() {
        colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        context = RenderService.makeContext(device: MTLCreateSystemDefaultDevice())
    }

    /// Working space is extended linear sRGB (correct exposure and blending);
    /// the output is encoded to sRGB, which is also the space the LUTs expect.
    static func makeContext(device: MTLDevice?) -> CIContext {
        var options: [CIContextOption: Any] = [:]
        if let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) {
            options[.workingColorSpace] = linear
        }
        if let sRGB = CGColorSpace(name: CGColorSpace.sRGB) {
            options[.outputColorSpace] = sRGB
        }
        if let device {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }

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
        guard extent.width >= 1, extent.height >= 1,
              let cgImage = context.createCGImage(output, from: extent, format: .RGBA8, colorSpace: colorSpace) else {
            return nil
        }
        return RenderedPhoto(image: UIImage(cgImage: cgImage), cgImage: cgImage,
                             pixelWidth: cgImage.width, pixelHeight: cgImage.height)
    }

    func makeUIImage(from output: CIImage) -> UIImage? {
        let extent = output.extent.integral
        guard extent.width >= 1, extent.height >= 1,
              let cgImage = context.createCGImage(output, from: extent, format: .RGBA8, colorSpace: colorSpace) else {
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
                let result = HDRFusion.fuse(frames, context: self.context)
                continuation.resume(returning: result)
            }
        }
    }

    /// Decodes JPEG / HEIC / PNG / TIFF data, or develops a RAW / Apple ProRAW DNG
    /// with `CIRAWFilter` (which applies the DNG's embedded baseline look and
    /// honours its orientation metadata). The result is always upright and
    /// normalised to a zero origin.
    static func decode(data: Data) -> CIImage? {
        let uti = PhotoExporter.imageUTI(of: data)
        if isRAWType(uti) {
            guard let filter = CIRAWFilter(imageData: data, identifierHint: uti) else { return nil }
            filter.isDraftModeEnabled = false
            guard let output = filter.outputImage else { return nil }
            return RenderPipeline.normalize(output)
        }
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        return RenderPipeline.normalize(image)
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
