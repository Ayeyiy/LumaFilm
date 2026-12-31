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
            return L("成片与导出编码为 sRGB：兼容性最好，所有相册 / 屏幕显示一致。",
                     "Renders and exports are encoded as sRGB: best compatibility, identical everywhere.")
        case .displayP3:
            return L("成片与导出按 Display P3 编码并嵌入 P3 色彩标签（P3 屏幕 / 相册里按 P3 呈现）；胶片查表与编辑固定在 sRGB 域，保证与 sRGB 模式观感一致不偏色。",
                     "Renders and exports are encoded and tagged as Display P3 (shown as P3 on P3 screens / in Photos). LUT lookups and editing stay in a fixed sRGB domain so colours match sRGB mode exactly.")
        }
    }

    static let storageKey = "develop.colorSpaceMode"

    static var current: ColorSpaceMode {
        ColorSpaceMode(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .auto
    }
}

/// Concrete colour spaces for one render pass.
///
/// The working space is **always** gamma-encoded sRGB (extended range). The
/// film `.cube` LUTs are baked sRGB → sRGB, so keeping the working space
/// gamma-encoded sRGB means `CIColorCube` evaluates the cube directly on the
/// exact values it was baked for — no linear ↔ sRGB encode/decode wrappers,
/// no colour-management folding, nothing Core Image can reinterpret.
///
/// The colour-space setting therefore only selects the **output** encoding:
/// sRGB or Display P3 (which Core Image converts from the sRGB working space
/// when the CGImage / file is written).
struct ResolvedColorSpaces: Sendable {
    let mode: ColorSpaceMode
    let isWideGamut: Bool
    /// Fixed working space (extended linear sRGB).
    let working: CGColorSpace
    /// Output / export space: sRGB or Display P3.
    let output: CGColorSpace

    /// "sRGB" or "Display P3".
    var label: String { isWideGamut ? "Display P3" : "sRGB" }
}

/// Resolves `ColorSpaceMode` into concrete `CGColorSpace`s.
enum ColorSpaceResolver {
    private static let lock = NSLock()
    private static var wideGamutCapable = false

    private static let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let p3Space = CGColorSpace(name: CGColorSpace.displayP3) ?? sRGBSpace
    /// Standard Core Image working space: **extended linear sRGB**.
    ///
    /// v1.0.11–v1.0.16 set this to gamma-encoded `extendedSRGB` to try to make
    /// `CIColorCube` read sRGB values. Core Image's processing pipeline is
    /// linear, so a non-linear working space made the input conversion decode
    /// to linear while the output conversion treated the values as already
    /// display-encoded — every rendered frame came out gamma-decoded once
    /// (dark, crushed, warm). The film LUT no longer goes through
    /// `CIColorCube` (see `LUTRenderer`, which converts explicitly), so the
    /// context can use the standard linear working space again.
    static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? sRGBSpace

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
        return ResolvedColorSpaces(
            mode: mode,
            isWideGamut: wide,
            working: workingSpace,
            output: wide ? p3Space : sRGBSpace
        )
    }
}
