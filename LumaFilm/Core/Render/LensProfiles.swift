import Foundation

/// A vintage-lens optical character profile, independent of the film look.
///
/// The lens stage models light *before* the film captures it: barrel
/// distortion, lateral chromatic aberration, field-curvature corner softness,
/// natural vignetting, veiling glare (lifted blacks / reduced contrast) and —
/// the Helios signature — rotating "swirl" bokeh. Colour grading remains the
/// job of the film LUT (`LookSettings`), so any lens combines freely with any
/// film.
///
/// Reference notes for Helios 44-2 58mm f/2 ("八羽怪"): a Soviet copy of the
/// Carl Zeiss Jena Biotar 58/2 — double-Gauss, 6 elements in 4 groups, 8
/// aperture blades, single coated. Wide open its strong optical/mechanical
/// vignetting (口径蚀) clips the entrance pupil into lemon / cat's-eye shapes
/// toward the frame edge, and the Biotar formula adds strong field curvature:
/// out-of-focus highlights at the edges become radially stretched and their
/// long axes rotate around the optical axis, so a busy bright background
/// appears to spin in a vortex ("旋焦"). The effect is strongest at f/2,
/// disappears by about f/4, and the centre stays sharp. The lens also flares
/// and hazes easily against strong backlight (single coating).
struct LensProfile: Codable, Hashable, Identifiable {
    let id: String
    /// Short badge label shown on the viewfinder chip.
    let shortName: String
    /// Full display name, e.g. "Helios 44-2 58mm f/2".
    let name: String
    /// Maker / era line, e.g. "KMZ · 八羽怪".
    let brand: String
    let taglineZh: String
    let taglineEn: String

    /// Barrel (positive) distortion strength; 0 = no distortion.
    let distortion: Double
    /// Lateral chromatic aberration at the frame edge (relative radial shift).
    let chromaticAberration: Double
    /// Corner softness from field curvature: blur radius at the corner as a
    /// fraction of the short image edge.
    let edgeSoftness: Double
    /// Natural optical vignetting, 0...1.
    let vignette: Double
    /// Veiling glare: lifted blacks / lowered contrast, 0...1.
    let veilingGlare: Double
    /// Swirl bokeh strength: the maximum tangential sweep at the frame corner
    /// as a fraction of the short image edge (the arc blur runs along circles
    /// around the optical axis, growing with r^2 like the cat's-eye
    /// vignetting; asymmetric weights give the comet-like highlight tails).
    /// 0 = no swirl.
    let swirl: Double

    var tagline: String { L(taglineZh, taglineEn) }

    var isActive: Bool {
        distortion > 0.0005 || chromaticAberration > 0.0005 || edgeSoftness > 0.0005
            || vignette > 0.0005 || veilingGlare > 0.0005 || swirl > 0.0005
    }
}

/// Built-in lens profiles. `nil` id means the standard (neutral) lens.
enum LensCatalog {
    /// UserDefaults key persisting the selected lens id.
    static let storageKey = "camera.lensID"

    /// Helios 44-2 58 mm f/2 ("八羽怪"): the Soviet Biotar copy famous for its
    /// swirly bokeh. The swirl pass models the rotational out-of-focus smear
    /// (tangential arc growing toward the corners); because the camera feed
    /// carries no depth map the swirl is applied around a sharp centre rather
    /// than only to optically out-of-focus areas, so busy/bright backgrounds
    /// show it best.
    static let helios44 = LensProfile(
        id: "helios44",
        shortName: "八羽怪",
        name: "Helios 44-2 58mm f/2",
        brand: "KMZ · 八羽怪",
        taglineZh: "苏式老标准镜（蔡司 Biotar 58/2 仿制，双高斯 6 片 4 组、8 片光圈）：焦外沿圆周旋转成漩涡，越靠边越强；边缘发软、轻微桶形、色散、暗角，逆光发灰",
        taglineEn: "Soviet-era Biotar copy (double-Gauss, 8 blades): rotating swirl bokeh that grows toward the corners, soft field-curved edges, mild barrel, fringing, vignetting and veiling haze",
        distortion: 0.06,
        chromaticAberration: 0.0045,
        edgeSoftness: 0.022,
        vignette: 0.42,
        veilingGlare: 0.20,
        swirl: 0.24
    )

    /// Generic classic 50 mm f/1.4: gentler version of the old-glass look with
    /// a faint swirl.
    static let classic50 = LensProfile(
        id: "classic50",
        shortName: "老镜 50",
        name: "Classic 50mm f/1.4",
        brand: "Vintage Standard",
        taglineZh: "低反差、柔和高光、轻微暗角与边角发软、很轻的旋转焦外",
        taglineEn: "Low-contrast vintage standard lens: soft highlights, gentle vignetting, edge softening and a faint swirl",
        distortion: 0.02,
        chromaticAberration: 0.0022,
        edgeSoftness: 0.008,
        vignette: 0.30,
        veilingGlare: 0.12,
        swirl: 0.05
    )

    static let all: [LensProfile] = [helios44, classic50]

    static func profile(id: String?) -> LensProfile? {
        guard let id, !id.isEmpty else { return nil }
        return all.first { $0.id == id }
    }
}
