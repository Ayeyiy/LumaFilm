import Foundation

/// All on-device storage lives under Application Support/LumaFilm. Nothing
/// leaves the device: LUTs, presets and exports are plain files owned by the app.
enum AppDirectories {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("LumaFilm", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Imported `.cube` files.
    static var luts: URL { ensure(root.appendingPathComponent("LUTs", isDirectory: true)) }
    /// Temporary files written for sharing presets / photos.
    static var exports: URL { ensure(root.appendingPathComponent("Exports", isDirectory: true)) }

    static var lutIndexFile: URL { root.appendingPathComponent("luts_index.json") }
    static var presetsFile: URL { root.appendingPathComponent("presets.json") }

    @discardableResult
    private static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
