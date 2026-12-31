import Foundation
import SwiftUI

/// Owns the catalogue of looks: the 13 spektrafilm looks baked into the app
/// bundle plus any `.cube` files the user imported. Parsed LUTs are cached so
/// the render pipeline only ever asks for a cube by id.
///
/// All members are expected to be used from the main thread (views, camera
/// model, editor model); parsing happens lazily on first request.
final class LUTLibrary: ObservableObject, @unchecked Sendable {
    static let shared = LUTLibrary()

    /// Identifier prefix for user-imported LUTs in `LookSettings`.
    static let userPrefix = "user:"

    @Published private(set) var manifest: LUTManifest?
    @Published private(set) var looks: [FilmLook] = []
    @Published private(set) var imported: [UserLUT] = []
    @Published private(set) var favoriteIDs: Set<String> = []
    /// Bumped whenever the catalogue changes, so live previews can re-resolve cubes.
    @Published private(set) var revision: Int = 0
    /// Non-nil when the bundled manifest failed to load.
    @Published private(set) var loadError: String?

    private final class CubeBox {
        let lut: CubeLUT
        init(_ lut: CubeLUT) { self.lut = lut }
    }

    private let cache = NSCache<NSString, CubeBox>()
    private let adaptedLock = NSLock()
    private var adaptedCubes: [String: CubeLUT] = [:]
    private var adaptedOrder: [String] = []
    private var swatchCache: [String: [Color]] = [:]
    private var foldersFavoritesKey = "lut.favorites.v1"
    private let userDirectory: URL
    private let indexURL: URL

    init() {
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 24
        userDirectory = AppDirectories.luts
        indexURL = AppDirectories.lutIndexFile
        loadManifest()
        loadImported()
        loadFavorites()
    }

    // MARK: - Loading

    private func loadManifest() {
        guard let url = Bundle.main.url(forResource: "LUTManifest", withExtension: "json") else {
            loadError = L("未找到内置胶片清单 LUTManifest.json。", "Bundled LUTManifest.json is missing.")
            return
        }
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(LUTManifest.self, from: data)
            manifest = decoded
            looks = decoded.looks
        } catch {
            loadError = L("内置胶片清单解析失败：\(error.localizedDescription)",
                          "Could not parse the bundled LUT manifest: \(error.localizedDescription)")
        }
    }

    private func loadImported() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let stored = try? decoder.decode([UserLUT].self, from: data) else { return }
        // Drop entries whose file disappeared (e.g. restored from an old backup).
        imported = stored.filter { FileManager.default.fileExists(atPath: userDirectory.appendingPathComponent($0.filename).path) }
    }

    private func saveImported() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(imported) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func loadFavorites() {
        let stored = UserDefaults.standard.stringArray(forKey: foldersFavoritesKey) ?? []
        favoriteIDs = Set(stored)
    }

    private func saveFavorites() {
        UserDefaults.standard.set(Array(favoriteIDs), forKey: foldersFavoritesKey)
    }

    private func touch() {
        revision &+= 1
    }

    // MARK: - Lookup

    func look(for id: String) -> FilmLook? {
        looks.first { $0.id == id }
    }

    func userLUT(for lutID: String) -> UserLUT? {
        guard lutID.hasPrefix(Self.userPrefix) else { return nil }
        let raw = String(lutID.dropFirst(Self.userPrefix.count))
        return imported.first { $0.id.uuidString == raw }
    }

    func isUserLUT(_ id: String) -> Bool { id.hasPrefix(Self.userPrefix) }

    /// Human readable title for a primary/secondary LUT slot.
    func title(for id: String?) -> String {
        guard let id else { return L("原片", "Original") }
        if let look = look(for: id) { return look.displayTitle }
        if let lut = userLUT(for: id) { return lut.name }
        return L("不可用的 LUT", "Unavailable LUT")
    }

    func subtitle(for id: String) -> String {
        if let look = look(for: id) { return look.tagline }
        if let lut = userLUT(for: id) { return L("我的 LUT · \(lut.size)³", "My LUT · \(lut.size)³") }
        return L("文件缺失", "Missing file")
    }

    var allLookIDs: [String] {
        looks.map(\.id) + imported.map(\.lutID)
    }

    /// Filter for the Looks tab. `category` is "all", "fav", "user" or a look category.
    func filteredIDs(category: String, includeBuiltin: Bool = true) -> [String] {
        switch category {
        case "all":
            return (includeBuiltin ? looks.map(\.id) : []) + imported.map(\.lutID)
        case "fav":
            let builtin = includeBuiltin ? looks.map(\.id).filter { favoriteIDs.contains($0) } : []
            return builtin + imported.map(\.lutID).filter { favoriteIDs.contains($0) }
        case "user":
            return imported.map(\.lutID)
        default:
            return includeBuiltin ? looks.filter { $0.category == category }.map(\.id) : []
        }
    }

    /// Built-in looks order for camera strip / film pickers: favourites first.
    func orderedBuiltinIDs(favoritesFirst: Bool) -> [String] {
        guard favoritesFirst else { return looks.map(\.id) }
        let favs = looks.filter { favoriteIDs.contains($0.id) }.map(\.id)
        let rest = looks.filter { !favoriteIDs.contains($0.id) }.map(\.id)
        return favs + rest
    }

    // MARK: - Favourites

    func isFavorite(_ id: String) -> Bool { favoriteIDs.contains(id) }

    func toggleFavorite(_ id: String) {
        if favoriteIDs.contains(id) {
            favoriteIDs.remove(id)
        } else {
            favoriteIDs.insert(id)
        }
        saveFavorites()
        touch()
    }

    // MARK: - Cubes

    private func fileURL(forLUTID id: String) -> URL? {
        if id.hasPrefix(Self.userPrefix) {
            guard let lut = userLUT(for: id) else { return nil }
            return userDirectory.appendingPathComponent(lut.filename)
        }
        guard let look = look(for: id) else { return nil }
        let fileName = (look.file as NSString).lastPathComponent
        let stem = (fileName as NSString).deletingPathExtension
        // Built-in LUTs are copied into the bundle as a folder reference "LUTs".
        if let url = Bundle.main.url(forResource: stem, withExtension: "cube", subdirectory: "LUTs") {
            return url
        }
        return Bundle.main.url(forResource: stem, withExtension: "cube")
    }

    /// Returns the parsed LUT for a library id, loading and caching it on demand.
    func cube(for id: String?) -> CubeLUT? {
        guard let id, !id.isEmpty else { return nil }
        if let cached = cache.object(forKey: id as NSString) { return cached.lut }
        guard let url = fileURL(forLUTID: id), let parsed = try? CubeLUT(contentsOf: url) else { return nil }
        cache.setObject(CubeBox(parsed), forKey: id as NSString, cost: parsed.rgbaData.count + parsed.rgb.count * 4)
        return parsed
    }

    /// Resolves every LUT referenced by `settings` into one value passed to renderers.
    /// Each cube is re-baked for the domain Core Image's `CIColorCube` actually
    /// uses on this device (`LUTDomainProbe`), so the film look is identical no
    /// matter how the context's working colour space is handled.
    func resolve(_ settings: LookSettings) -> ResolvedCubes {
        let model = LUTDomainProbe.current
        var cubes: [String: CubeLUT] = [:]
        let ids = [settings.primaryLookID, settings.secondaryLookID].compactMap { $0 }
        for id in ids where cubes[id] == nil {
            if let lut = cube(for: id) {
                cubes[id] = adaptedCube(lut, id: id, model: model)
            }
        }
        return ResolvedCubes(cubes: cubes)
    }

    /// Cached re-baked cube for `(look id, detected domain)`. Only a handful
    /// are kept: an adapted table at 64³ is ~7 MB in memory.
    private func adaptedCube(_ lut: CubeLUT, id: String, model: LUTDomainModel) -> CubeLUT {
        guard !model.usesRawTable else { return lut }
        let key = "\(id)|\(model.rawValue)"
        adaptedLock.lock()
        if let cached = adaptedCubes[key] {
            adaptedLock.unlock()
            return cached
        }
        adaptedLock.unlock()

        let adapted = lut.adapted(for: model)

        adaptedLock.lock()
        if adaptedCubes[key] == nil {
            adaptedCubes[key] = adapted
            adaptedOrder.append(key)
            while adaptedOrder.count > 4, let oldest = adaptedOrder.first {
                adaptedOrder.removeFirst()
                adaptedCubes.removeValue(forKey: oldest)
            }
        }
        adaptedLock.unlock()
        return adapted
    }

    // MARK: - Swatches

    /// Six-stop colour swatch for a look card: read from the manifest for
    /// built-in looks, sampled from the cube for imported LUTs.
    func swatchColors(for id: String) -> [Color] {
        if let cached = swatchCache[id] { return cached }
        var colors: [Color]
        if let look = look(for: id), look.swatch.count >= 2 {
            colors = look.swatch.map { Color(hex: $0) }
        } else if let lut = cube(for: id) {
            colors = lut.swatchHexColors().map { Color(hex: $0) }
        } else {
            colors = [Palette.raised, Palette.raisedHigh]
        }
        swatchCache[id] = colors
        return colors
    }

    // MARK: - Import / rename / delete

    enum ImportError: LocalizedError {
        case unreadable
        case duplicate(String)

        var errorDescription: String? {
            switch self {
            case .unreadable:
                return L("无法读取所选文件。", "The selected file could not be read.")
            case .duplicate(let name):
                return L("已经导入过同名的 LUT：\(name)", "A LUT named \(name) has already been imported.")
            }
        }
    }

    /// Validates and copies a `.cube` file into the app's LUT folder.
    @discardableResult
    func importLUT(from url: URL) throws -> UserLUT {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let resourceValues = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = resourceValues?.fileSize, size > CubeLUT.maxFileBytes {
            throw CubeLUT.ParseError.tooLarge
        }
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            throw ImportError.unreadable
        }
        let sourceName = url.lastPathComponent
        let parsed = try CubeLUT(data: data, filename: sourceName)
        let baseName = (sourceName as NSString).deletingPathExtension

        var name = baseName
        if imported.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            name = uniqueName(from: baseName)
        }

        let id = UUID()
        let storedName = "\(id.uuidString).cube"
        let destination = userDirectory.appendingPathComponent(storedName)
        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            throw ImportError.unreadable
        }

        let lut = UserLUT(id: id, name: name, filename: storedName, createdAt: Date(), size: parsed.size, sourceName: sourceName)
        imported.insert(lut, at: 0)
        saveImported()
        touch()
        return lut
    }

    private func uniqueName(from base: String) -> String {
        var index = 2
        while imported.contains(where: { $0.name.caseInsensitiveCompare("\(base) \(index)") == .orderedSame }) {
            index += 1
        }
        return "\(base) \(index)"
    }

    func rename(_ lut: UserLUT, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = imported.firstIndex(where: { $0.id == lut.id }) else { return }
        imported[index].name = String(trimmed.prefix(48))
        saveImported()
        touch()
    }

    func delete(_ lut: UserLUT) {
        guard let index = imported.firstIndex(where: { $0.id == lut.id }) else { return }
        let removed = imported.remove(at: index)
        try? FileManager.default.removeItem(at: userDirectory.appendingPathComponent(removed.filename))
        cache.removeObject(forKey: removed.lutID as NSString)
        swatchCache.removeValue(forKey: removed.lutID)
        if favoriteIDs.remove(removed.lutID) != nil {
            saveFavorites()
        }
        saveImported()
        touch()
    }
}
