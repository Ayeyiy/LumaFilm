import Foundation
import ImageIO
import Photos
import UIKit

/// Storage layer for the in-app capture roll, backed by the **system Photos
/// library**.
///
/// Every finished shot is saved to Photos as a film render asset (full
/// resolution, film edge included). The roll only remembers that asset's
/// `localIdentifier` in `roll.json`; grid tiles and the detail viewer read the
/// image straight from Photos:
///
/// - grid tiles request a display-sized image through `PHImageManager`
///   (`PHImageRequestOptions.isNetworkAccessAllowed = false`), so whatever
///   version is available locally — original, or the local proxy when iCloud
///   Optimize Storage holds only a smaller copy — is what gets shown;
/// - tapping a tile requests the full-size image the same way and shows it in
///   the pinch-zoomable viewer.
///
/// Deleting a photo in the Photos app removes it from the roll as well (the
/// library is the source of truth). Nothing here ever deletes from Photos:
/// pruning the roll only forgets the identifier.
///
/// Legacy entries written by builds ≤ v1.0.30 have no `assetIdentifier`; their
/// sandbox files (`<id>.jpg`) are still readable for display and are removed
/// only when the entry itself drops off the roll.
enum RollArchive {

    struct Entry: Codable {
        let id: UUID
        let createdAt: Date
        let savedOriginal: Bool
        let usedRAW: Bool
        let usedHDR: Bool
        /// Local identifier of the film render asset saved in Photos. `nil` for
        /// legacy sandbox-file entries from earlier builds.
        let assetIdentifier: String?
    }

    /// How many developed renders the roll keeps. Older entries drop off the
    /// tail of the index (the Photos assets themselves are never touched).
    static let maxEntries = 60

    private static let fm = FileManager.default

    // MARK: - Photos access

    /// True when the app may read the Photos library (full or limited access).
    static var canReadLibrary: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    static func asset(for identifier: String) -> PHAsset? {
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
        return result.firstObject
    }

    /// Subset of `identifiers` that still exist in the Photos library. Returns
    /// an empty set when the app has no read access (callers must check
    /// `canReadLibrary` before treating a missing id as deleted).
    static func aliveAssetIDs(_ identifiers: [String]) -> Set<String> {
        guard !identifiers.isEmpty else { return [] }
        let result = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var alive = Set<String>()
        result.enumerateObjects { asset, _, _ in
            alive.insert(asset.localIdentifier)
        }
        return alive
    }

    /// Display-sized image straight from Photos (network disabled: whatever is
    /// stored locally is returned, original or iCloud-optimized proxy).
    static func requestImage(
        assetID: String,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFit
    ) async -> UIImage? {
        guard let asset = asset(for: assetID) else { return nil }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.version = .current
        return await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            let box = ImageRequestBox(continuation)
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: contentMode,
                options: options
            ) { image, info in
                if let image {
                    box.finish(image)
                } else if (info?[PHImageCancelledKey] as? Bool) == true {
                    box.finish(nil)
                } else if info?[PHImageErrorKey] != nil {
                    box.finish(nil)
                } else if (info?[PHImageResultIsDegradedKey] as? Bool) == false {
                    box.finish(nil)
                }
                // A degraded proxy with no final image yet: keep waiting for
                // the next callback; any image that does arrive is accepted.
            }
        }
    }

    /// Full-size original from Photos (network disabled; falls back to a large
    /// display-size request if the maximum-size request yields nothing).
    static func requestFullImage(assetID: String) async -> UIImage? {
        guard let asset = asset(for: assetID) else { return nil }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .none
        options.version = .current
        let full: UIImage? = await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            let box = ImageRequestBox(continuation)
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: PHImageManagerMaximumSize,
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                if let image {
                    box.finish(image)
                } else if (info?[PHImageCancelledKey] as? Bool) == true {
                    box.finish(nil)
                } else if info?[PHImageErrorKey] != nil {
                    box.finish(nil)
                } else if (info?[PHImageResultIsDegradedKey] as? Bool) == false {
                    box.finish(nil)
                }
            }
        }
        if let full { return full }
        return await requestImage(assetID: assetID, targetSize: CGSize(width: 2400, height: 2400))
    }

    /// Resumes the continuation exactly once, whatever order / number of times
    /// `PHImageManager` invokes its result handler.
    private final class ImageRequestBox {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<UIImage?, Never>?

        init(_ continuation: CheckedContinuation<UIImage?, Never>) {
            self.continuation = continuation
        }

        func finish(_ image: UIImage?) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: image)
        }
    }

    // MARK: - Legacy sandbox files (entries from builds ≤ v1.0.30)

    /// Application Support/LumaFilm/Roll — created on first access.
    static func directory() -> URL? {
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("LumaFilm/Roll", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private static let knownExtensions = ["jpg", "heic", "png"]

    /// Legacy archived file for `id` (builds ≤ v1.0.30), whichever container
    /// it was written in.
    static func fileURL(for id: UUID) -> URL? {
        guard let dir = directory() else { return nil }
        for ext in knownExtensions {
            let url = dir.appendingPathComponent("\(id.uuidString).\(ext)")
            if fm.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    static func legacyThumbnailURL(for id: UUID) -> URL? {
        directory()?.appendingPathComponent("\(id.uuidString)-thumb.jpg")
    }

    /// Removes only sandbox files (legacy entries); Photos assets are never
    /// deleted by the app.
    static func deleteLegacyFiles(id: UUID) {
        if let dir = directory() {
            for ext in knownExtensions {
                try? fm.removeItem(at: dir.appendingPathComponent("\(id.uuidString).\(ext)"))
            }
            if let legacy = legacyThumbnailURL(for: id) {
                try? fm.removeItem(at: legacy)
            }
        }
    }

    /// Display-sized decode of a legacy sandbox file.
    static func previewImage(for url: URL, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    /// Full-resolution decode of a legacy sandbox file.
    static func fullImage(for url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateImageAtIndex(
                source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              ) else {
            return nil
        }
        return UIImage(cgImage: cg, scale: 1, orientation: orientation(of: source))
    }

    private static func orientation(of source: CGImageSource) -> UIImage.Orientation {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let raw = props[kCGImagePropertyOrientation] as? UInt32 else {
            return .up
        }
        switch raw {
        case 2: return .upMirrored
        case 3: return .down
        case 4: return .downMirrored
        case 5: return .leftMirrored
        case 6: return .right
        case 7: return .rightMirrored
        case 8: return .left
        default: return .up
        }
    }

    // MARK: - Index

    private static func indexURL() -> URL? {
        directory()?.appendingPathComponent("roll.json")
    }

    static func loadIndex() -> [Entry] {
        guard let url = indexURL(),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            return []
        }
        return entries
    }

    static func saveIndex(_ entries: [Entry]) {
        guard let url = indexURL(), let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
