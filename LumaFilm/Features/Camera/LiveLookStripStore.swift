import Combine
import CoreImage
import ImageIO
import CoreVideo
import SwiftUI
import UIKit

/// One look to render for the camera strip.
private struct LiveStripRequest: Sendable {
    let key: String
    let settings: LookSettings
}

/// Renders the live viewfinder through every look of the camera strip so each
/// chip previews its own film style on the scene in front of the lens in real
/// time (instead of a static colour swatch).
///
/// Timing: a loop owned by the store snapshots the newest preview buffer every
/// `refreshInterval`, downsamples it once and runs `RenderPipeline` once per
/// look on a private queue. Every chip uses the exact `LookSettings` that
/// tapping it would apply, so the strip and the viewfinder always agree.
@MainActor
final class LiveLookStripStore: ObservableObject {
    /// Rendered chips keyed by look id; `originalKey` holds the untouched frame.
    @Published private(set) var images: [String: UIImage] = [:]

    static let originalKey = "original"

    private weak var app: AppModel?
    private var loop: Task<Void, Never>?
    private let queue = DispatchQueue(label: "com.lumafilm.camera.livestrip", qos: .userInitiated)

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
                await self.refreshOnce()
                try? await Task.sleep(for: LiveStripRenderer.refreshInterval)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    // MARK: - Refresh

    private func refreshOnce() async {
        guard let app, app.camera.status == .running,
              let frame = app.camera.previewStore.latestFrame() else { return }

        let base = app.cameraSettings
        let ids: [String?] = [nil] + app.library.allLookIDs
        let requests = ids.map { id -> LiveStripRequest in
            var settings = app.cameraLook(bySelecting: id, from: base)
            // Random grain would shimmer at chip size on every refresh; keep
            // the colour / tone / texture character but drop the per-frame noise.
            settings.grain = 0
            return LiveStripRequest(key: id ?? Self.originalKey, settings: settings)
        }
        let library = app.library
        let rendered = await LiveStripRenderer.render(
            frame: frame,
            requests: requests,
            library: library,
            queue: queue
        )
        if let rendered, !rendered.isEmpty {
            images = rendered
        }
    }
}

/// Off-main renderer for the live strip. File-scope so none of it is
/// actor-isolated: the capture buffer, `LookSettings` and `ResolvedCubes` are
/// all safe to hand to the private render queue.
private enum LiveStripRenderer {
    /// Long edge of a rendered chip in pixels (168 px ≈ 50 pt chip on a 3× screen).
    static let longEdge: CGFloat = 168
    /// Time between two strip refreshes.
    static let refreshInterval: Duration = .milliseconds(320)

    /// Downsamples the camera frame once, then runs the pipeline for every look.
    static func render(
        frame: PreviewFrameStore.Frame,
        requests: [LiveStripRequest],
        library: LUTLibrary,
        queue: DispatchQueue
    ) async -> [String: UIImage]? {
        await withCheckedContinuation { continuation in
            queue.async {
                let result = autoreleasepool { () -> [String: UIImage]? in
                    guard let base = downsample(frame, longEdge: longEdge) else { return nil }
                    var output: [String: UIImage] = [:]
                    output.reserveCapacity(requests.count)
                    for request in requests {
                        let cubes = library.resolve(request.settings)
                        let processed = RenderPipeline.process(base, settings: request.settings, cubes: cubes)
                        if let image = RenderService.shared.makeUIImage(from: processed) {
                            output[request.key] = image
                        }
                    }
                    return output
                }
                continuation.resume(returning: result)
            }
        }
    }

    /// Converts the BGRA preview buffer to an sRGB-tagged `CIImage`, applies the
    /// preview orientation and scales it down so every LUT pass works on a small
    /// raster. The orientation must match the viewfinder (raw buffers are
    /// unrotated on the connection; the renderer rotates them).
    private static func downsample(_ frame: PreviewFrameStore.Frame, longEdge: CGFloat) -> CIImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let source = CIImage(cvPixelBuffer: frame.buffer, options: [.colorSpace: colorSpace])
            .oriented(frame.orientation)
        let extent = source.extent
        let longest = max(extent.width, extent.height)
        guard longest > 1 else { return nil }
        let scaled = source.applyingFilter("CILanczosScaleTransform", parameters: [
            "inputScale": longEdge / longest,
            "inputAspectRatio": 1.0,
        ])
        guard let raster = RenderService.shared.makeUIImage(from: scaled),
              let cgImage = raster.cgImage else { return nil }
        return RenderPipeline.normalize(CIImage(cgImage: cgImage))
    }
}
