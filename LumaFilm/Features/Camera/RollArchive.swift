import Foundation
import UIKit

/// On-disk archive for the in-app capture roll.
///
/// Every finished shot keeps two small files here:
///
/// - `<id>.jpg`      — the film render downsampled to a review size
///                     (long edge ~1600 px), which the detail sheet shows and
///                     shares;
/// - `<id>-thumb.jpg` — a 150 px square thumbnail for the two-column grid.
///
/// `roll.json` holds the metadata index (newest first, capped at
/// `maxEntries`). Untouched originals are **not** archived here: they only go
/// to the system Photos library, so the in-app gallery never shows raw / DNG
/// captures.
enum RollArchive {

    struct Entry: Codable {
        let id: UUID
        let createdAt: Date
        let savedOriginal: Bool
        let usedRAW: Bool
        let usedHDR: Bool
    }

    /// How many developed renders the roll keeps. Older entries drop off the
    /// tail and their files are removed.
    static let maxEntries = 60

    private static let fm = FileManager.default

    // MARK: - Locations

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

    static func reviewURL(for id: UUID) -> URL? {
        directory()?.appendingPathComponent("\(id.uuidString).jpg")
    }

    static func thumbnailURL(for id: UUID) -> URL? {
        directory()?.appendingPathComponent("\(id.uuidString)-thumb.jpg")
    }

    private static func indexURL() -> URL? {
        directory()?.appendingPathComponent("roll.json")
    }

    // MARK: - Files

    /// Aspect-preserving preview of the render (long edge `maxDimension`).
    /// The roll grid shows the film render itself — the whole frame, not a
    /// square centre crop — so the archived preview keeps the original aspect.
    static func makeThumbnail(from review: UIImage, maxDimension: CGFloat = 600) -> UIImage {
        let size = review.size
        let longest = max(size.width, size.height)
        guard longest > 0 else { return review }
        let scale = min(1, maxDimension / longest)
        let target = CGSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            review.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// Writes the review-sized render and its full-frame preview for one roll
    /// item. Called from the background development task; returns the two URLs
    /// (`nil` when either file could not be written).
    @discardableResult
    static func write(review: UIImage, id: UUID) -> (review: URL, thumbnail: URL)? {
        let thumbnail = makeThumbnail(from: review)
        guard let reviewURL = reviewURL(for: id),
              let thumbURL = thumbnailURL(for: id),
              let reviewData = review.jpegData(compressionQuality: 0.9),
              let thumbData = thumbnail.jpegData(compressionQuality: 0.86) else {
            return nil
        }
        do {
            try reviewData.write(to: reviewURL, options: .atomic)
            try thumbData.write(to: thumbURL, options: .atomic)
            return (reviewURL, thumbURL)
        } catch {
            return nil
        }
    }

    static func delete(id: UUID) {
        if let url = reviewURL(for: id) { try? fm.removeItem(at: url) }
        if let url = thumbnailURL(for: id) { try? fm.removeItem(at: url) }
    }

    // MARK: - Index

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
