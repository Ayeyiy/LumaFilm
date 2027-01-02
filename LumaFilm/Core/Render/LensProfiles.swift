import Foundation

/// A vintage-lens optical character profile, independent of the film look.
///
/// The lens stage models light *before* the film captures it: barrel
/// distortion, lateral chromatic aberration, field-curvature corner softness,
/// natural vignetting and veiling glare (lifted blacks / reduced contrast).
/// Colour grading remains the job of the film LUT (`LookSettings`), so any
/// lens combines freely with any film.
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

    var tagline: String { L(taglineZh, taglineEn) }

    var isActive: Bool {
        distortion > 0.0005 || chromaticAberration > 0.0005 || edgeSoftness > 0.0005
            || vignette > 0.0005 || veilingGlare > 0.0005
    }
}

/// Built-in lens profiles. `nil` id means the standard (neutral) lens.
enum LensCatalog {
    /// UserDefaults key persisting the selected lens id.
    static let storageKey = "camera.lensID"

    /// Helios 44-2 58 mm f/2 ("八羽怪"): the Soviet standard lens famous for
    /// its swirly bokeh. V1 models the frame-wide optical signature; the
    /// swirl bokeh itself needs depth/defocus separation and is a later
    /// finishing pass.
    static let helios44 = LensProfile(
        id: "helios44",
        shortName: "八羽怪",
        name: "Helios 44-2 58mm f/2",
        brand: "KMZ · 八羽怪",
        taglineZh: "苏式老标准镜：边缘场曲发软、轻微桶形、紫绿边、自然暗角；招牌旋焦留给成片增强",
        taglineEn: "Soviet-era 58 mm: soft field-curved corners, mild barrel, fringing, natural vignetting (swirl bokeh comes as a finishing pass)",
        distortion: 0.06,
        chromaticAberration: 0.0045,
        edgeSoftness: 0.016,
        vignette: 0.42,
        veilingGlare: 0.20
    )

    /// Generic classic 50 mm f/1.4: gentler version of the old-glass look.
    static let classic50 = LensProfile(
        id: "classic50",
        shortName: "老镜 50",
        name: "Classic 50mm f/1.4",
        brand: "Vintage Standard",
        taglineZh: "低反差、柔和高光、轻微暗角与边角发软的老镜头质感",
        taglineEn: "Low-contrast vintage standard lens: soft highlights, gentle vignetting and edge softening",
        distortion: 0.02,
        chromaticAberration: 0.0022,
        edgeSoftness: 0.008,
        vignette: 0.30,
        veilingGlare: 0.12
    )

    static let all: [LensProfile] = [helios44, classic50]

    static func profile(id: String?) -> LensProfile? {
        guard let id, !id.isEmpty else { return nil }
        return all.first { $0.id == id }
    }
}
