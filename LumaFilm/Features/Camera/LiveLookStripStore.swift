import Combine
import CoreImage
import ImageIO
import Metal
import CoreVideo
import SwiftUI
import UIKit

/// One look to render for the camera strip: the chip key plus the exact
/// settings and resolved LUT cubes tapping that chip would apply.
private struct LiveStripRequest {
    let key: String
    let settings: LookSettings
    let cubes: ResolvedCubes
}

/// Renders the live viewfinder through every visible chip of the film strip so
/// each chip previews its own film style on the scene in front of the lens in
/// real time (instead of a static colour swatch).
///
/// Performance notes:
/// - Only chips currently laid out by the lazy strip are rendered; scrolling to
///   a new chip schedules a render for it.
/// - Work is skipped when the camera frame generation has not changed (e.g.
///   while the session reconfigures for a lens swap).
/// - All chips are rendered with one dedicated Metal `CIContext` into a single
///   atlas and read back once per cycle, instead of one GPU→CPU readback per
///   chip through the shared export context.
@MainActor
final class LiveLookStripStore: ObservableObject {
    /// Rendered chips keyed by look id; `originalKey` holds the untouched frame.
    @Published private(set) var images: [String: UIImage] = [:]

    static let originalKey = "original"

    private weak var app: AppModel?
    private var loop: Task<Void, Never>?
    private let queue = DispatchQueue(label: "com.lumafilm.camera.livestrip", qos: .userInitiated)

    /// Chip keys the lazy strip currently has on screen. Empty means "no
    /// visibility report yet" — the first cycle then renders every look.
    private var visibleKeys: Set<String> = []
    private var hasVisibility = false
    private var lastGeneration: UInt64 = 0
    private var isRendering = false
    /// Set when a chip scrolls into view between ticks; forces one refresh even
    /// if the preview frame generation is unchanged.
    private var needsForcedRefresh = false

    func image(for lookID: String?) -> UIImage? {
        images[lookID ?? Self.originalKey]
    }

    /// Starts the refresh loop; safe to call again while it is already running.
    func start(app: AppModel) {
        self.app = app
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(for: LiveStripRenderer.refreshInterval)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// Called by chips as they enter / leave the viewport of the horizontal
    /// strip. Only visible chips are rendered each cycle.
    func setVisible(_ key: String, _ visible: Bool) {
        if visible {
            hasVisibility = true
            if visibleKeys.insert(key).inserted {
                needsForcedRefresh = true
            }
        } else {
            visibleKeys.remove(key)
        }
    }

    // MARK: - Refresh

    private func refresh() async {
        guard let app, app.camera.status == .running,
              let frame = app.camera.previewStore.latestFrame() else { return }
        let generation = frame.generation
        guard needsForcedRefresh || generation != lastGeneration else { return }
        guard !isRendering else { return }
        isRendering = true
        needsForcedRefresh = false
        lastGeneration = generation
        defer { isRendering = false }

        let base = app.cameraSettings
        let library = app.library
        let ids: [String?] = [nil] + library.allLookIDs
        let visible = visibleKeys
        let onlyVisible = hasVisibility && !visible.isEmpty
        let requests: [LiveStripRequest] = ids.compactMap { id in
            let key = id ?? Self.originalKey
            if onlyVisible, !visible.contains(key) { return nil }
            var settings = app.cameraLook(bySelecting: id, from: base)
            // Random grain would shimmer at chip size on every refresh; keep
            // the colour / tone / texture character but drop the per-frame noise.
            settings.grain = 0
            return LiveStripRequest(key: key, settings: settings, cubes: library.resolve(settings))
        }
        guard !requests.isEmpty else { return }
        let rendered = await LiveStripRenderer.render(
            frame: frame,
            requests: requests,
            queue: queue
        )
        if let rendered, !rendered.isEmpty {
            // Merge so chips scrolled out of view keep showing their last
            // rendered preview when they come back; visible chips refresh
            // every cycle.
            var merged = images
            merged.merge(rendered) { _, new in new }
            images = merged
        }
    }
}

/// Off-main renderer for the live strip. File-scope so none of it is
/// actor-isolated: the capture buffer, `LookSettings`, `ResolvedCubes` and the
/// dedicated `CIContext` are safe to hand to the private render queue.
private enum LiveStripRenderer {
    /// Long edge of a rendered chip in pixels (168 px ≈ 50 pt chip on a 3× screen).
    static let longEdge: CGFloat = 168
    /// Time between two strip refreshes.
    static let refreshInterval: Duration = .milliseconds(250)

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// Dedicated Metal-backed context: strip tiles never queue behind editor /
    /// export / thumbnail renders on `RenderService.shared`, and its single
    /// atlas readback per cycle keeps GPU sync stalls minimal.
    private static let context: CIContext = RenderService.makeContext(device: MTLCreateSystemDefaultDevice())

    /// Downsamples the camera frame once, renders every requested look into one
    /// atlas image (single readback) and splits the atlas into per-chip images.
    static func render(
        frame: PreviewFrameStore.Frame,
        requests: [LiveStripRequest],
        queue: DispatchQueue
    ) async -> [String: UIImage]? {
        await withCheckedContinuation { continuation in
            queue.async {
                let result = autoreleasepool { () -> [String: UIImage]? in
                    renderAtlas(frame: frame, requests: requests)
                }
                continuation.resume(returning: result)
            }
        }
    }

    private static func renderAtlas(
        frame: PreviewFrameStore.Frame,
        requests: [LiveStripRequest]
    ) -> [String: UIImage]? {
        guard let base = downsample(frame, longEdge: longEdge) else { return nil }
        let extent = base.extent.integral
        guard extent.width > 1, extent.height > 1, !requests.isEmpty else { return nil }
        let tileWidth = extent.width
        let tileHeight = extent.height
        let count = requests.count
        let columns = min(count, 4)
        let rows = (count + columns - 1) / columns
        let atlasRect = CGRect(x: 0, y: 0, width: tileWidth * CGFloat(columns), height: tileHeight * CGFloat(rows))

        var atlas = CIImage(color: CIColor(red: 12.0 / 255.0, green: 12.0 / 255.0, blue: 15.0 / 255.0, alpha: 1.0))
            .cropped(to: atlasRect)
        let tileExtent = CGRect(x: 0, y: 0, width: tileWidth, height: tileHeight)
        for (index, request) in requests.enumerated() {
            let processed = RenderPipeline.normalize(
                RenderPipeline.process(base, settings: request.settings, cubes: request.cubes)
            )
            let source = processed.extent
            guard source.width > 1, source.height > 1 else { continue }
            // Aspect-fill the look's output into the tile, matching how the
            // chip displays it (`scaledToFill`); a cropped aspect ratio or a
            // rotation therefore still fills the whole chip.
            let cover = max(tileWidth / source.width, tileHeight / source.height)
            let fittedWidth = source.width * cover
            let fittedHeight = source.height * cover
            let tile = processed
                .transformed(by: CGAffineTransform(scaleX: cover, y: cover))
                .transformed(by: CGAffineTransform(
                    translationX: (tileWidth - fittedWidth) / 2,
                    y: (tileHeight - fittedHeight) / 2
                ))
                .cropped(to: tileExtent)
            let column = index % columns
            let row = index / columns
            // Core Image's y axis points up: row 0 is placed at the top of the
            // atlas so the CGImage crop below (y down) can mirror the layout.
            let offset = CGAffineTransform(
                translationX: CGFloat(column) * tileWidth,
                y: CGFloat(rows - 1 - row) * tileHeight
            )
            atlas = tile.transformed(by: offset).composited(over: atlas)
        }

        guard let atlasImage = context.createCGImage(atlas, from: atlasRect, format: .RGBA8, colorSpace: colorSpace) else {
            return nil
        }
        var output: [String: UIImage] = [:]
        output.reserveCapacity(count)
        for (index, request) in requests.enumerated() {
            let column = index % columns
            let row = index / columns
            let rect = CGRect(
                x: CGFloat(column) * tileWidth,
                y: CGFloat(row) * tileHeight,
                width: tileWidth,
                height: tileHeight
            )
            guard let piece = atlasImage.cropping(to: rect) else { continue }
            output[request.key] = UIImage(cgImage: piece)
        }
        return output
    }

    /// Converts the BGRA preview buffer to an sRGB-tagged `CIImage`, applies the
    /// preview orientation and scales it down once to a small raster that every
    /// look in the cycle reuses. The raster is materialised with a single tiny
    /// readback: keeping the scale lazy made Core Image re-run the full 4K
    /// source downsample for every visible look on every refresh, which was the
    /// main source of GPU contention with the viewfinder.
    private static func downsample(_ frame: PreviewFrameStore.Frame, longEdge: CGFloat) -> CIImage? {
        let source = CIImage(cvPixelBuffer: frame.buffer, options: [.colorSpace: colorSpace])
            .oriented(frame.orientation)
        let extent = source.extent
        let longest = max(extent.width, extent.height)
        guard longest > 1 else { return nil }
        let normalised = RenderPipeline.normalize(source)
        let scale = longEdge / longest
        let scaled = normalised.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let bounds = scaled.extent.integral
        guard bounds.width >= 1, bounds.height >= 1,
              let cgImage = context.createCGImage(scaled, from: bounds, format: .RGBA8, colorSpace: colorSpace) else {
            return nil
        }
        return RenderPipeline.normalize(CIImage(cgImage: cgImage))
    }
}
