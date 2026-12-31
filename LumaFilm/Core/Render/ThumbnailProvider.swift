import CoreImage
import UIKit

/// Renders and caches small "what would this LUT do to my photo" thumbnails for
/// the editor's film strip. The base image is a tiny square crop of the photo
/// currently being edited, so every LUT chip shows a live preview.
final class ThumbnailProvider {
    static let shared = ThumbnailProvider()

    private let cache = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "com.lumafilm.thumbnails", qos: .userInitiated)

    private init() {
        cache.countLimit = 240
    }

    /// Returns a square thumbnail (side = `sideScale` × `maxSide` points at 3x,
    /// capped by the pixel budget) for `lookID` applied to `source`.
    func thumbnail(
        photoToken: UUID,
        source: CIImage,
        lookID: String?,
        cube: CubeLUT?,
        maxSide: CGFloat,
        intensity: Double = 1.0
    ) async -> UIImage? {
        let key = "\(photoToken.uuidString)|\(lookID ?? "original")|\(Int(maxSide))|\(Int(intensity * 100))|\(ColorSpaceResolver.current.label)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        return await withCheckedContinuation { continuation in
            queue.async {
                if let cached = self.cache.object(forKey: key) {
                    continuation.resume(returning: cached)
                    return
                }
                var settings = LookSettings()
                settings.primaryLookID = lookID
                settings.primaryIntensity = intensity
                var cubes = ResolvedCubes()
                if let lookID, let cube { cubes.cubes[lookID] = cube }
                let image = RenderService.shared.renderPreviewImage(source, settings: settings, cubes: cubes, maxDimension: maxSide)
                if let image {
                    self.cache.setObject(image, forKey: key)
                }
                continuation.resume(returning: image)
            }
        }
    }

    func clear() {
        cache.removeAllObjects()
    }

    /// Centre-crops an image to a square and scales it down for use as a LUT thumbnail base.
    static func squareBase(from source: CIImage, side: CGFloat) -> CIImage {
        let extent = source.extent
        let edge = min(extent.width, extent.height)
        let crop = CGRect(
            x: extent.origin.x + (extent.width - edge) / 2,
            y: extent.origin.y + (extent.height - edge) / 2,
            width: edge,
            height: edge
        )
        let square = source.cropped(to: crop)
        let scale = side / max(edge, 1)
        return square.applyingFilter("CILanczosScaleTransform", parameters: [
            "inputScale": scale,
            "inputAspectRatio": 1.0,
        ])
    }
}
