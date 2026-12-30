import Foundation

/// A saved look ("formula"): LUT slots, adjustments and film texture, without
/// any photo. Portable as a `.lumafilm` JSON file.
struct LookPreset: Codable, Identifiable, Hashable {
    static let fileExtension = "lumafilm"
    static let schemaVersion = 1
    static let appIdentifier = "LumaFilm"

    var schema: Int
    var app: String
    var id: UUID
    var name: String
    var settings: LookSettings
    var createdAt: Date

    init(id: UUID = UUID(), name: String, settings: LookSettings, createdAt: Date = Date()) {
        self.schema = Self.schemaVersion
        self.app = Self.appIdentifier
        self.id = id
        self.name = name
        self.settings = settings
        self.createdAt = createdAt
    }

    /// Tolerant decoding so presets survive schema additions.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? Self.schemaVersion
        app = try c.decodeIfPresent(String.self, forKey: .app) ?? Self.appIdentifier
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        settings = try c.decodeIfPresent(LookSettings.self, forKey: .settings) ?? LookSettings()
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

/// Persists saved formulas in Application Support/LumaFilm/presets.json and
/// handles `.lumafilm` import / export.
final class PresetStore: ObservableObject {
    static let shared = PresetStore()

    @Published private(set) var presets: [LookPreset] = []

    enum PresetError: LocalizedError {
        case unreadable
        case invalidFormat(String)
        case exportFailed

        var errorDescription: String? {
            switch self {
            case .unreadable:
                return L("无法读取配方文件。", "The formula file could not be read.")
            case .invalidFormat(let reason):
                return L("这不是有效的 LumaFilm 配方文件：\(reason)",
                         "This is not a valid LumaFilm formula file: \(reason)")
            case .exportFailed:
                return L("无法生成分享文件。", "The share file could not be created.")
            }
        }
    }

    private let fileURL = AppDirectories.presetsFile

    init() {
        load()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        presets = (try? decoder.decode([LookPreset].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(presets) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Mutations

    @discardableResult
    func add(name: String, settings: LookSettings) -> LookPreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? L("未命名配方", "Untitled Formula") : String(trimmed.prefix(40))
        let preset = LookPreset(name: title, settings: settings)
        presets.insert(preset, at: 0)
        save()
        return preset
    }

    func rename(_ preset: LookPreset, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        presets[index].name = String(trimmed.prefix(40))
        save()
    }

    func delete(_ preset: LookPreset) {
        presets.removeAll { $0.id == preset.id }
        save()
    }

    // MARK: - Sharing

    private static func fileSafeName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "formula" : String(cleaned.prefix(48))
    }

    /// Writes the preset as a `.lumafilm` JSON file for sharing.
    func exportFile(for preset: LookPreset) throws -> URL {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(preset) else { throw PresetError.exportFailed }
        let shortID = preset.id.uuidString.prefix(6)
        let url = AppDirectories.exports.appendingPathComponent("\(Self.fileSafeName(preset.name))-\(shortID).\(LookPreset.fileExtension)")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw PresetError.exportFailed
        }
        return url
    }

    /// Reads a `.lumafilm` file produced by LumaFilm (or a compatible build).
    @discardableResult
    func importPreset(from url: URL) throws -> LookPreset {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { throw PresetError.unreadable }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var preset: LookPreset
        do {
            preset = try decoder.decode(LookPreset.self, from: data)
        } catch {
            throw PresetError.invalidFormat(error.localizedDescription)
        }
        if preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preset.name = L("导入的配方", "Imported Formula")
        }
        if presets.contains(where: { $0.id == preset.id }) {
            preset.id = UUID()
        }
        if let clash = presets.first(where: { $0.name.caseInsensitiveCompare(preset.name) == .orderedSame }) {
            preset.name = "\(clash.name) \(L("副本", "Copy"))"
        }
        presets.insert(preset, at: 0)
        save()
        return preset
    }
}
