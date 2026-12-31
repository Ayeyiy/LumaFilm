import CoreGraphics
import Foundation
import UIKit

/// RAW / DNG decoder engine selectable in Settings.
///
/// Applies to RAW / DNG files, including Apple ProRAW DNG captures and RAW
/// photos imported into the darkroom. Non-RAW formats (HEIC / JPEG / PNG /
/// TIFF) always use ImageIO.
enum RawDecoderMode: String, CaseIterable, Identifiable {
    case auto
    case libraw
    case apple

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return L("自动", "Auto")
        case .libraw: return "LibRAW"
        case .apple: return L("Apple 解码", "Apple decoder")
        }
    }

    var detail: String {
        switch self {
        case .auto:
            return L("优先用 Apple Core Image（CIRAWFilter，与系统相册一致），解码失败时自动回退 LibRAW。",
                     "Uses Apple's Core Image RAW engine (CIRAWFilter, matching the system Photos app) first and falls back to LibRAW if it fails.")
        case .libraw:
            return L("用 LibRaw 0.21.4 解码（与桌面 rawpy 同源：相机白平衡 + 相机色彩矩阵 + 去马赛克 + sRGB 16 位输出），失败时回退 Apple 解码。",
                     "Decodes with LibRaw 0.21.4 (same engine as desktop rawpy: as-shot white balance, camera colour matrix, demosaic, 16-bit sRGB output). Falls back to the Apple decoder on failure.")
        case .apple:
            return L("用 Apple CIRAWFilter 解码（系统 RAW 引擎，支持 Apple ProRAW 内嵌观感与降噪），失败时回退 LibRAW。",
                     "Decodes with Apple's CIRAWFilter (system RAW engine with Apple ProRAW embedded look and noise reduction). Falls back to LibRAW on failure.")
        }
    }

    static let storageKey = "develop.rawDecoderMode"

    static var current: RawDecoderMode {
        RawDecoderMode(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .auto
    }
}

/// Output / working colour space selectable in Settings.
enum ColorSpaceMode: String, CaseIterable, Identifiable {
    case auto
    case sRGB
    case displayP3

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return L("自动", "Auto")
        case .sRGB: return "sRGB"
        case .displayP3: return "Display P3"
        }
    }

    var detail: String {
        switch self {
        case .auto:
            return L("跟随屏幕：支持广色域的机型（P3 屏幕）用 Display P3，其他机型用 sRGB。",
                     "Follows the display: Display P3 on wide-gamut (P3) screens, sRGB on the rest.")
        case .sRGB:
            return L("全链路 sRGB：兼容性最好；超出 sRGB 的宽色域颜色会被压缩。",
                     "Full sRGB pipeline: best compatibility; colours outside sRGB are clipped.")
        case .displayP3:
            return L("Display P3 广色域：取景、解码、成片与导出都编码为 P3；胶片 LUT 仍在 sRGB 域查表并按线性光转换回 P3。",
                     "Display P3 wide gamut: viewfinder, decoding, renders and exports are all encoded as P3. Film LUTs still look up in sRGB and are converted back to P3 in linear light.")
        }
    }

    static let storageKey = "develop.colorSpaceMode"

    static var current: ColorSpaceMode {
        ColorSpaceMode(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .auto
    }
}

/// Concrete colour spaces for one render pass.
struct ResolvedColorSpaces: Sendable {
    let mode: ColorSpaceMode
    let isWideGamut: Bool
    let working: CGColorSpace
    let output: CGColorSpace
    /// Linear working (P3) → linear sRGB, row-major 3×3. `nil` when the working
    /// space is already linear sRGB (no conversion needed).
    let workingToSRGB: [CGFloat]?
    /// Linear sRGB → linear working (P3), row-major 3×3. `nil` in sRGB mode.
    let srgbToWorking: [CGFloat]?

    /// "sRGB" or "Display P3".
    var label: String { isWideGamut ? "Display P3" : "sRGB" }

    /// Space used for textures / CVPixelBuffers holding display-encoded output.
    var display: CGColorSpace { output }
}

/// Resolves `ColorSpaceMode` into concrete `CGColorSpace`s and the linear-light
/// conversion matrices between the Display P3 and sRGB primaries.
enum ColorSpaceResolver {
    private static let lock = NSLock()
    private static var wideGamutCapable = false

    private static let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let p3Space = CGColorSpace(name: CGColorSpace.displayP3) ?? sRGBSpace
    private static let sRGBLinear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? sRGBSpace
    private static let p3Linear = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? sRGBLinear

    /// Linear Display P3 → linear sRGB (D65, Bradford-adapted primaries).
    static let workingToSRGBMatrix: [CGFloat] = [
        1.2249401763, -0.2249401763, 0.0,
        -0.0420569547, 1.0420569547, 0.0,
        -0.0196375546, -0.0786360456, 1.0982736002,
    ]
    /// Linear sRGB → linear Display P3 (exact inverse of the above).
    static let srgbToWorkingMatrix: [CGFloat] = [
        0.8224619687, 0.1775380313, 0.0,
        0.0331941987, 0.9668058013, 0.0,
        0.0170826301, 0.0723974407, 0.9105199292,
    ]

    /// Must be called once from the main thread (AppModel.init) so that render
    /// threads only read the cached flag and never touch UIKit.
    static func prepareOnMain() {
        var wide = false
        if let screen = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.screen {
            wide = screen.traitCollection.displayGamut == .P3
        }
        lock.lock()
        wideGamutCapable = wide
        lock.unlock()
    }

    static var deviceSupportsWideGamut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return wideGamutCapable
    }

    static var current: ResolvedColorSpaces { resolve(ColorSpaceMode.current) }

    static func resolve(_ mode: ColorSpaceMode) -> ResolvedColorSpaces {
        let wide: Bool
        switch mode {
        case .auto: wide = deviceSupportsWideGamut
        case .sRGB: wide = false
        case .displayP3: wide = true
        }
        if wide {
            return ResolvedColorSpaces(
                mode: mode,
                isWideGamut: true,
                working: p3Linear,
                output: p3Space,
                workingToSRGB: workingToSRGBMatrix,
                srgbToWorking: srgbToWorkingMatrix
            )
        }
        return ResolvedColorSpaces(
            mode: mode,
            isWideGamut: false,
            working: sRGBLinear,
            output: sRGBSpace,
            workingToSRGB: nil,
            srgbToWorking: nil
        )
    }
}
