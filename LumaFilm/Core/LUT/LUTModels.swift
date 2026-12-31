import Foundation

// MARK: - Built-in looks (baked from spektrafilm)

/// One built-in film look shipped in `LUTManifest.json` and `Resources/LUTs`.
struct FilmLook: Codable, Hashable, Identifiable {
    struct Bake: Codable, Hashable {
        let bakeName: String?
        let stopsAboveMidgray: Double?
        let inputGain: Double?
        let created: String?
    }

    let id: String
    let name: String
    let brand: String
    let taglineZh: String
    let taglineEn: String
    let film: String
    let print: String?
    let category: String
    let categoryZh: String
    let categoryEn: String
    let kind: String
    let file: String
    let resolution: Int
    let title: String?
    let sha256: String
    let bytes: Int
    let swatch: [String]
    let defaultIntensity: Double
    let defaultExposure: Double
    let bake: Bake?

    /// "Kodak Portra 400"
    var displayTitle: String { "\(brand) \(name)" }
    /// Localised one-line mood description.
    var tagline: String { L(taglineZh, taglineEn) }
    /// Localised category label ("人像" / "Portrait").
    var categoryLabel: String { L(categoryZh, categoryEn) }
    var filmDisplay: String { Self.prettySlug(film) }
    var printDisplay: String? { print.map(Self.prettySlug) }
    /// "负片" / "电影负片"
    var kindLabel: String {
        switch kind {
        case "cinema": return L("电影负片 → 电影正片", "Cinema negative → print film")
        default: return L("彩色负片 → 相纸", "Colour negative → paper")
        }
    }

    /// "kodak_portra_400" -> "Kodak Portra 400", "kodak_2383" -> "Kodak 2383".
    static func prettySlug(_ slug: String) -> String {
        slug.split(separator: "_").map { token -> String in
            let text = String(token)
            if text.contains(where: { $0.isNumber }) { return text.uppercased() }
            return text.prefix(1).uppercased() + text.dropFirst()
        }.joined(separator: " ")
    }
}

struct LUTManifest: Codable {
    let schema: Int
    let generator: String
    let spektrafilmProject: String
    let spektrafilmCommit: String
    let spektrafilmLicense: String
    let lutAuthor: String
    let bakedAt: String
    let inputColorSpace: String
    let outputColorSpace: String
    let resolution: Int
    let stopsAboveMidgray: Double
    let reversalPlaceholderPrint: String?
    let notes: String
    let looks: [FilmLook]
}

// MARK: - User-imported LUTs

/// A `.cube` file imported by the user. Stored as `<uuid>.cube` in Application Support.
struct UserLUT: Codable, Hashable, Identifiable {
    let id: UUID
    var name: String
    let filename: String
    let createdAt: Date
    let size: Int
    let sourceName: String?

    /// Library-wide identifier used by `LookSettings` ("user:<uuid>").
    var lutID: String { "user:\(id.uuidString)" }
}

// MARK: - Resolved LUT cubes for rendering

/// Cube instances needed by one render, resolved on the main thread so that
/// render code can run on any queue without touching the library.
///
/// Cubes are stored exactly as baked (sRGB → sRGB). `cube(for:model:)` returns
/// the variant re-baked for the colour domain Core Image actually uses on the
/// calling render path (see `LUTDomainProbe`); the raw table is returned
/// untouched when the domain is already sRGB.
struct ResolvedCubes: Sendable {
    var cubes: [String: CubeLUT] = [:]

    func cube(for id: String?, model: LUTDomainModel = LUTDomainProbe.stillModel) -> CubeLUT? {
        guard let id, let raw = cubes[id] else { return nil }
        return AdaptedCubeCache.shared.adapted(raw, model: model)
    }
}
