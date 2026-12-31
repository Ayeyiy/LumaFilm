import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import Metal

/// Which gamma domain Core Image's `CIColorCube` actually uses when rendering
/// through a given API.
///
/// The film `.cube` files are baked sRGB-encoded → sRGB-encoded. The render
/// contexts ask Core Image for a gamma-encoded sRGB working space
/// (`ColorSpaceResolver.workingSpace`), which *should* mean a plain
/// `CIColorCube` receives the sRGB-encoded values the cube was baked for.
/// On device this cannot be assumed: the v1.0.8–v1.0.13 rounds showed that the
/// working-space setting does not reliably take effect for colour cubes (the
/// cube still evaluated on linear-light values, turning the film look into
/// crushed black shadows with a red push on warm light) — and different
/// Core Image render APIs did not even agree with each other.
///
/// Instead of trusting the configuration, the app **measures** every render
/// path at launch with the real Portra 400 cube (`LUTDomainProbe`) and
/// re-bakes the LUT table for the domain that is really in effect on that
/// path. The final pixels then always equal what evaluating the original
/// `.cube` directly on sRGB-encoded pixels would give.
enum LUTDomainModel: String, Sendable, CaseIterable {
    /// Cube receives sRGB-encoded values, output is shown as-is (the ideal case).
    case gammaInGammaOut
    /// Cube receives linear-light values; its output is treated as linear light
    /// and encoded to sRGB by Core Image when rendered.
    case linearInLinearOut
    /// Cube receives linear-light values; its output is shown as-is.
    case linearInGammaOut
    /// Cube receives sRGB-encoded values; its output is treated as linear light.
    case gammaInLinearOut
    /// The probe output matched none of the four models (for example the cube
    /// filter did nothing at all). No correction is applied.
    case unrecognized

    /// Input values reaching `CIColorCube` are linear light.
    var isLinearInput: Bool { self == .linearInLinearOut || self == .linearInGammaOut }
    /// `CIColorCube` output is interpreted as linear light.
    var isLinearOutput: Bool { self == .linearInLinearOut || self == .gammaInLinearOut }
    /// Whether the raw baked table can be used unchanged.
    var usesRawTable: Bool { self == .gammaInGammaOut || self == .unrecognized }

    /// Short human readable description shown in Settings.
    var detail: String {
        switch self {
        case .gammaInGammaOut:
            return L("sRGB 直通（无需校正）", "sRGB straight through (no correction needed)")
        case .linearInLinearOut:
            return L("线性输入 / 线性输出 → 已自动烘焙线性域 LUT",
                     "linear in / linear out → LUT re-baked for the linear domain")
        case .linearInGammaOut:
            return L("线性输入 → 已自动烘焙线性域 LUT",
                     "linear in → LUT re-baked for the linear domain")
        case .gammaInLinearOut:
            return L("线性输出 → 已自动校正 LUT 输出",
                     "linear out → LUT output pre-decoded")
        case .unrecognized:
            return L("未识别（查表输出既非原值也非任一模型）→ 未校正",
                     "unrecognised (output matched no model) → no correction")
        }
    }
}

/// Measures how `CIColorCube` treats values on each render path, using the
/// real Portra 400 cube and three grey levels.
enum LUTDomainProbe {
    /// The two render paths that do not necessarily share Core Image's colour
    /// handling: stills / darkroom (rendered with `createCGImage`) and the live
    /// viewfinder (rendered into a Metal texture from a camera pixel buffer).
    enum Path: String, CaseIterable {
        case still
        case preview
    }

    private static let lock = NSLock()
    private static var models: [Path: LUTDomainModel] = [:]
    private static var observed: [Path: [Int]] = [:]

    /// Grey levels (8-bit sRGB) fed through the probe cube. The four models
    /// predict clearly different outputs for the real Portra 400 cube, e.g.
    /// 64 → 101 / 68 / 15 / 169, so the match is unambiguous.
    private static let levels: [UInt8] = [64, 128, 192]

    static var stillModel: LUTDomainModel { model(for: .still) }
    static var previewModel: LUTDomainModel { model(for: .preview) }

    static func model(for path: Path) -> LUTDomainModel {
        lock.lock()
        if let cached = models[path] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let (detected, values) = run(path)
        lock.lock()
        models[path] = detected
        observed[path] = values
        lock.unlock()
        return detected
    }

    /// The measured red-channel output bytes for the three grey inputs
    /// (e.g. "101·193·214"), shown in Settings as raw diagnostics.
    static func observedText(for path: Path) -> String {
        _ = model(for: path)
        lock.lock()
        defer { lock.unlock() }
        guard let values = observed[path], !values.isEmpty else { return "—" }
        return values.map(String.init).joined(separator: "·")
    }

    /// Full Settings line: model description plus the measured bytes.
    static func detail(for path: Path) -> String {
        let text = model(for: path).detail
        return "\(text)（实测 64/128/192 → \(observedText(for: path))）"
    }

    // sRGB transfer functions (IEC 61966-2-1), the same curves the `.cube`
    // tables were baked with.
    static func decode(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
    }

    static func encode(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        return x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1.0 / 2.4) - 0.055
    }

    // MARK: - Probing

    private static func run(_ path: Path) -> (LUTDomainModel, [Int]) {
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else {
            return (.gammaInGammaOut, [])
        }
        let cube = LUTLibrary.shared.cube(for: "portra400") ?? syntheticCube()
        guard let cube else { return (.gammaInGammaOut, []) }

        let input: CIImage
        let context: CIContext
        switch path {
        case .still:
            context = RenderService.shared.context(for: ColorSpaceResolver.current)
            guard let image = makeGrayImage(levels, space: sRGB) else {
                return (.gammaInGammaOut, [])
            }
            input = CIImage(cgImage: image)
        case .preview:
            context = RenderService.shared.context(for: ColorSpaceResolver.resolve(.sRGB))
            guard let buffer = makeGrayBuffer(levels) else {
                return (.gammaInGammaOut, [])
            }
            input = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: sRGB])
        }

        let graded = input.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": cube.size,
            "inputCubeData": cube.rgbaData,
        ])
        let extent = CGRect(x: 0, y: 0, width: levels.count, height: 1)

        let observedValues: [Int]
        switch path {
        case .still:
            guard let cg = context.createCGImage(graded, from: extent, format: .RGBA8, colorSpace: sRGB),
                  let providerData = cg.dataProvider?.data else {
                return (.gammaInGammaOut, [])
            }
            let data = providerData as Data
            let bytes = [UInt8](data)
            let bytesPerPixel = max(cg.bitsPerPixel / 8, 1)
            observedValues = (0..<levels.count).map { index in
                let offset = index * bytesPerPixel
                return offset < bytes.count ? Int(bytes[offset]) : 0
            }
        case .preview:
            guard let device = MTLCreateSystemDefaultDevice(),
                  let queue = device.makeCommandQueue(),
                  let commandBuffer = queue.makeCommandBuffer() else {
                return (.gammaInGammaOut, [])
            }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: levels.count,
                height: 1,
                mipmapped: false
            )
            descriptor.usage = [.shaderRead, .renderTarget]
            descriptor.storageMode = .shared
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                return (.gammaInGammaOut, [])
            }
            context.render(graded, to: texture, commandBuffer: commandBuffer, bounds: extent, colorSpace: sRGB)
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            var raw = [UInt8](repeating: 0, count: levels.count * 4)
            raw.withUnsafeMutableBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                texture.getBytes(
                    base,
                    bytesPerRow: levels.count * 4,
                    from: MTLRegionMake2D(0, 0, levels.count, 1),
                    mipmapLevel: 0
                )
            }
            // BGRA8: red is the third byte of each texel.
            observedValues = (0..<levels.count).map { Int(raw[$0 * 4 + 2]) }
        }

        // Predict the red channel for each candidate model using the cube data
        // directly (no Core Image involved).
        var bestModel: LUTDomainModel = .unrecognized
        var bestError = Int.max
        for candidate in LUTDomainModel.allCases where candidate != .unrecognized {
            let predicted = predict(candidate, cube: cube)
            guard predicted.count == observedValues.count else { continue }
            let error = zip(observedValues, predicted).reduce(0) { $0 + abs($1.0 - $1.1) }
            if error < bestError {
                bestError = error
                bestModel = candidate
            }
        }
        // The four predictions are hundreds apart in total; anything above this
        // matches no known behaviour (e.g. the cube did nothing).
        if bestError > 30 { bestModel = .unrecognized }
        return (bestModel, observedValues)
    }

    private static func predict(_ model: LUTDomainModel, cube: CubeLUT) -> [Int] {
        levels.map { level in
            let s = Double(level) / 255.0
            let input = model.isLinearInput ? decode(s) : s
            let sampled = cube.sample(r: Float(input), g: Float(input), b: Float(input))
            let red = Double(sampled.x)
            let output = model.isLinearOutput ? encode(red) : red
            return Int((min(max(output, 0), 1) * 255.0).rounded())
        }
    }

    private static func makeGrayImage(_ levels: [UInt8], space: CGColorSpace) -> CGImage? {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(levels.count * 4)
        for value in levels {
            pixels.append(value)
            pixels.append(value)
            pixels.append(value)
            pixels.append(255)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: levels.count,
            height: 1,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: levels.count * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private static func makeGrayBuffer(_ levels: [UInt8]) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            levels.count,
            1,
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let pointer = base.assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        for (index, value) in levels.enumerated() {
            let offset = index * 4
            pointer[offset] = value
            pointer[offset + 1] = value
            pointer[offset + 2] = value
            pointer[offset + 3] = 255
        }
        _ = bytesPerRow
        return buffer
    }

    /// 2×2×2 cube that halves every channel — used only if the bundled
    /// Portra 400 cube cannot be loaded.
    private static func syntheticCube() -> CubeLUT? {
        var table: [Float] = []
        for b in 0..<2 {
            for g in 0..<2 {
                for r in 0..<2 {
                    table.append(Float(r) * 0.5)
                    table.append(Float(g) * 0.5)
                    table.append(Float(b) * 0.5)
                }
            }
        }
        return CubeLUT(size: 2, title: "probe", table: table)
    }
}

/// Cache of LUT tables re-baked for a detected domain, keyed by cube identity
/// and model. A re-baked 64³ table is ~7 MB, so only a handful are kept.
final class AdaptedCubeCache: @unchecked Sendable {
    static let shared = AdaptedCubeCache()

    private let lock = NSLock()
    private var storage: [String: CubeLUT] = [:]
    private var order: [String] = []

    func adapted(_ cube: CubeLUT, model: LUTDomainModel) -> CubeLUT {
        guard !model.usesRawTable else { return cube }
        let key = "\(cube.id)|\(model.rawValue)"
        lock.lock()
        if let cached = storage[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let made = cube.adapted(for: model)

        lock.lock()
        if storage[key] == nil {
            storage[key] = made
            order.append(key)
            while order.count > 6, let oldest = order.first {
                order.removeFirst()
                storage.removeValue(forKey: oldest)
            }
        }
        lock.unlock()
        return made
    }
}

extension CubeLUT {
    /// Resolution used when a table has to be re-baked onto a linear-light
    /// input grid. A linear grid is far coarser near black than an sRGB grid
    /// (33 steps leave the film toe ~10/255 off), so the linear-domain tables
    /// use a denser grid to keep the shadow lift accurate. 64 is the largest
    /// grid Core Image's 3D cube textures are commonly tested with.
    static let linearDomainSize = 64

    /// Returns a cube that produces the intended look under `model`.
    ///
    /// Want: `F_out(T(F_in(s))) = cube(s)` for an sRGB-encoded input `s`, where
    /// `F_in` / `F_out` are the identity (gamma working space) or the sRGB
    /// decode / encode (linear working space) according to `model`.
    ///
    /// - `gammaInGammaOut`    T = cube (raw table, nothing to do)
    /// - `gammaInLinearOut`   T(s) = decode(cube(s))
    /// - `linearInGammaOut`   T(x) = cube(encode(x))
    /// - `linearInLinearOut`  T(x) = decode(cube(encode(x)))
    func adapted(for model: LUTDomainModel) -> CubeLUT {
        guard !model.usesRawTable else { return self }
        let n = model.isLinearInput ? CubeLUT.linearDomainSize : size
        let denom = Float(max(n - 1, 1))
        let gammaInput = !model.isLinearInput
        let decodeOutput = model.isLinearOutput

        // Grid coordinates in the domain the cube will actually see.
        var coordinates = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(Float(i) / denom)
            coordinates[i] = Float(gammaInput ? t : LUTDomainProbe.encode(t))
        }

        var table = [Float](repeating: 0, count: n * n * n * 3)
        var cursor = 0
        for b in 0..<n {
            let bv = coordinates[b]
            for g in 0..<n {
                let gv = coordinates[g]
                for r in 0..<n {
                    let out = CubeLUT.sampleTable(rgb, n: size, r: coordinates[r], g: gv, b: bv)
                    if decodeOutput {
                        table[cursor] = Float(LUTDomainProbe.decode(Double(out.x)))
                        table[cursor + 1] = Float(LUTDomainProbe.decode(Double(out.y)))
                        table[cursor + 2] = Float(LUTDomainProbe.decode(Double(out.z)))
                    } else {
                        table[cursor] = out.x
                        table[cursor + 1] = out.y
                        table[cursor + 2] = out.z
                    }
                    cursor += 3
                }
            }
        }
        return CubeLUT(size: n, title: title, table: table)
    }
}
