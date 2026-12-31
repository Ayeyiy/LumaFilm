import CoreGraphics
import CoreImage
import Foundation

/// Which gamma domain Core Image's `CIColorCube` actually sees in this app's
/// render contexts.
///
/// The film `.cube` files are baked sRGB-encoded → sRGB-encoded. The render
/// contexts ask Core Image for a gamma-encoded sRGB working space
/// (`ColorSpaceResolver.workingSpace`), which *should* mean a plain
/// `CIColorCube` receives the sRGB-encoded values the cube was baked for.
/// On real devices that working-space option does not reliably take effect for
/// colour cubes: the cube still evaluates on linear-light values, which turns
/// the film look into crushed black shadows with a red push on warm light.
///
/// Instead of trusting the configuration, the app **measures** what Core Image
/// actually does once per launch with a tiny probe cube (`LUTDomainProbe`) and
/// re-bakes the LUT table for the domain that is really in effect. This makes
/// the film look independent of Core Image's colour management: whichever of
/// the four behaviours the OS exhibits, the final on-screen result is the same
/// as evaluating the original `.cube` directly on sRGB-encoded pixels.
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

    /// Input values reaching `CIColorCube` are linear light.
    var isLinearInput: Bool { self == .linearInLinearOut || self == .linearInGammaOut }
    /// `CIColorCube` output is interpreted as linear light.
    var isLinearOutput: Bool { self == .linearInLinearOut || self == .gammaInLinearOut }
    /// Whether the raw baked table can be used unchanged.
    var usesRawTable: Bool { self == .gammaInGammaOut }

    /// Short human readable description shown in Settings (also useful when
    /// diagnosing colour reports from a device).
    var detail: String {
        switch self {
        case .gammaInGammaOut:
            return L("sRGB 直通（无需校正）", "sRGB straight through (no correction needed)")
        case .linearInLinearOut:
            return L("线性输入 / 线性输出 → 已自动烘焙线性域 LUT",
                     "linear in / linear out → LUT re-baked for the linear domain")
        case .linearInGammaOut:
            return L("线性输入（工作空间设置未生效）→ 已自动烘焙线性域 LUT",
                     "linear in (working space ignored) → LUT re-baked for the linear domain")
        case .gammaInLinearOut:
            return L("线性输出 → 已自动校正 LUT 输出",
                     "linear out → LUT output pre-decoded")
        }
    }
}

/// Measures how `CIColorCube` treats values in the app's real render context.
enum LUTDomainProbe {
    private static let lock = NSLock()
    private static var cached: LUTDomainModel?

    /// Probe result, computed once and cached. Call from `AppModel.init` so the
    /// (tiny) probe render happens before the first frame instead of during a
    /// SwiftUI update.
    static var current: LUTDomainModel {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let model = run()
        cached = model
        return model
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

    /// Renders a 3-pixel sRGB grey ramp through a 2×2×2 cube that multiplies
    /// every channel by 0.5 and compares the output bytes with what each of
    /// the four possible `CIColorCube` domains predicts. The four predictions
    /// are far apart (e.g. grey 128 → 64 / 93 / 28 / 137), so the match is
    /// unambiguous.
    private static func run() -> LUTDomainModel {
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return .gammaInGammaOut }
        let levels: [UInt8] = [64, 128, 224]

        // 2×2×2 cube: out = in * 0.5. Trilinear interpolation reproduces the
        // linear function exactly, so the expected values below are closed form.
        var floats: [Float] = []
        for b in 0..<2 {
            for g in 0..<2 {
                for r in 0..<2 {
                    floats.append(Float(r) * 0.5)
                    floats.append(Float(g) * 0.5)
                    floats.append(Float(b) * 0.5)
                    floats.append(1)
                }
            }
        }
        let cubeData: Data = floats.withUnsafeBufferPointer { buffer -> Data in
            Data(buffer: buffer)
        }

        var pixels: [UInt8] = []
        pixels.reserveCapacity(levels.count * 4)
        for value in levels {
            pixels.append(value)
            pixels.append(value)
            pixels.append(value)
            pixels.append(255)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                  width: levels.count,
                  height: 1,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: levels.count * 4,
                  space: sRGB,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            return .gammaInGammaOut
        }

        let source = CIImage(cgImage: cgImage)
        let probed = source.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": 2,
            "inputCubeData": cubeData,
        ])
        let extent = probed.extent.integral
        guard extent.width >= 1, extent.height >= 1 else { return .gammaInGammaOut }

        // Same context factory as the viewfinder and the still renderer.
        let context = RenderService.shared.context(for: ColorSpaceResolver.resolve(.sRGB))
        var output = [UInt8](repeating: 0, count: levels.count * 4)
        output.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            context.render(
                probed,
                toBitmap: base,
                rowBytes: levels.count * 4,
                bounds: extent,
                format: .RGBA8,
                colorSpace: sRGB
            )
        }
        let observed = (0..<levels.count).map { Int(output[$0 * 4]) }

        func predicted(_ fIn: (Double) -> Double, _ fOut: (Double) -> Double) -> [Int] {
            levels.map { value in
                let s = Double(value) / 255.0
                let graded = 0.5 * fIn(s)
                return Int((fOut(graded) * 255.0).rounded())
            }
        }
        let candidates: [(LUTDomainModel, [Int])] = [
            (.gammaInGammaOut, predicted({ $0 }, { $0 })),
            (.linearInLinearOut, predicted(LUTDomainProbe.decode, LUTDomainProbe.encode)),
            (.linearInGammaOut, predicted(LUTDomainProbe.decode, { $0 })),
            (.gammaInLinearOut, predicted({ $0 }, LUTDomainProbe.encode)),
        ]

        var bestModel: LUTDomainModel = .gammaInGammaOut
        var bestError = Int.max
        for (model, expected) in candidates {
            let error = zip(observed, expected).reduce(0) { $0 + abs($1.0 - $1.1) }
            if error < bestError {
                bestError = error
                bestModel = model
            }
        }
        // The four predictions differ by >90 in total; anything above this is
        // not a recognisable pattern (e.g. the cube did nothing at all).
        return bestError <= 24 ? bestModel : .gammaInGammaOut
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
