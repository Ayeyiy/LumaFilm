import CoreVideo
import Foundation
import ImageIO

/// Thread-safe hand-off between the capture pipeline and the Metal viewfinder.
///
/// The video data output delegate only stores the newest pixel buffer (via
/// `submit`), the camera UI pushes the active look (via `update`) and the
/// camera side pushes the preview orientation (via `updateOrientation`), and
/// the MTKView delegate pulls a consistent snapshot once per display frame.
///
/// Why the orientation lives here instead of on the `AVCaptureConnection`:
/// the UI is portrait-only, and setting `videoRotationAngle` / `isVideoMirrored`
/// on the video data output connection was silently lost whenever the session
/// was reconfigured for a lens swap or a front/back flip. The buffers then
/// arrived in the sensor's native landscape orientation (rotated preview,
/// mixed orientations while switching). The video connection is therefore kept
/// at rotation 0 / unmirrored and the renderer rotates (and mirrors, for the
/// front camera) every frame deterministically from this value.
final class PreviewFrameStore: @unchecked Sendable {
    struct Snapshot {
        let buffer: CVPixelBuffer
        let settings: LookSettings
        let cubes: ResolvedCubes
        let orientation: CGImagePropertyOrientation
        let generation: UInt64
    }

    /// One raw frame plus the orientation it has to be displayed with and a
    /// monotonic generation so consumers can skip work when nothing new arrived.
    struct Frame {
        let buffer: CVPixelBuffer
        let orientation: CGImagePropertyOrientation
        let generation: UInt64
    }

    private let lock = NSLock()
    private var latestBuffer: CVPixelBuffer?
    private var orientation: CGImagePropertyOrientation = .right
    private var settings: LookSettings = .cameraDefault
    private var cubes = ResolvedCubes()
    /// Bumped whenever the displayed frame or its look can have changed, so
    /// the viewfinder and the film strip only redraw on genuinely new input.
    private var generation: UInt64 = 0

    func submit(_ buffer: CVPixelBuffer) {
        lock.lock()
        latestBuffer = buffer
        generation &+= 1
        lock.unlock()
    }

    func update(settings: LookSettings, cubes: ResolvedCubes) {
        lock.lock()
        self.settings = settings
        self.cubes = cubes
        generation &+= 1
        lock.unlock()
    }

    /// Sets the orientation for the active camera side: back camera frames are
    /// rotated 90° clockwise (`.right`), front camera frames are rotated and
    /// mirrored (`.leftMirrored`) like the system camera preview. When the
    /// orientation actually changes the stored frame is dropped so a frame of
    /// the other side is never drawn with the new orientation.
    func updateOrientation(front: Bool) {
        let next: CGImagePropertyOrientation = front ? .leftMirrored : .right
        lock.lock()
        if orientation != next {
            orientation = next
            latestBuffer = nil
            generation &+= 1
        }
        lock.unlock()
    }

    func snapshot() -> Snapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let buffer = latestBuffer else { return nil }
        return Snapshot(buffer: buffer, settings: settings, cubes: cubes,
                        orientation: orientation, generation: generation)
    }

    /// Strong reference to the newest camera frame (and its orientation), used
    /// by the live film-strip thumbnails. Retaining the buffer keeps the capture
    /// pool from recycling it while the strip renders from it.
    func latestFrame() -> Frame? {
        lock.lock()
        defer { lock.unlock() }
        guard let buffer = latestBuffer else { return nil }
        return Frame(buffer: buffer, orientation: orientation, generation: generation)
    }

    func clear() {
        lock.lock()
        latestBuffer = nil
        lock.unlock()
    }
}
