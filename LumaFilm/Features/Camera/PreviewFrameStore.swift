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
    /// Camera side of the frames currently flowing through the store.
    private var isFrontCamera = false
    /// Whether the raw buffers of the active camera arrive in portrait shape.
    /// Old iPhones mount every sensor in landscape (buffers are wide), while
    /// the iPhone 17 / Air / 17 Pro Center Stage front camera has a portrait
    /// square sensor (buffers are tall or square) and needs no 90° rotation.
    private var rawSensorIsPortrait = false
    private var hasSensorFrame = false
    private var settings: LookSettings = .cameraDefault
    private var cubes = ResolvedCubes()
    /// Bumped whenever the displayed frame or its look can have changed, so
    /// the viewfinder and the film strip only redraw on genuinely new input.
    private var generation: UInt64 = 0

    func submit(_ buffer: CVPixelBuffer) {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let portraitRaw = height >= width
        lock.lock()
        rawSensorIsPortrait = portraitRaw
        hasSensorFrame = true
        let nextOrientation = Self.displayOrientation(front: isFrontCamera, rawPortrait: portraitRaw)
        if orientation != nextOrientation {
            orientation = nextOrientation
        }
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

    /// Sets which camera side is active. The exact orientation is derived per
    /// frame from the raw buffer shape (see `displayOrientation(front:rawPortrait:)`),
    /// so it adapts to both the legacy landscape sensors and the portrait
    /// Center Stage front sensor on iPhone 17 / Air / 17 Pro. Switching sides
    /// drops the stored frame so a frame of the other side is never drawn with
    /// the new side's orientation.
    func updateOrientation(front: Bool) {
        lock.lock()
        if isFrontCamera != front {
            isFrontCamera = front
            hasSensorFrame = false
            latestBuffer = nil
            orientation = front ? .leftMirrored : .right
            generation &+= 1
        }
        lock.unlock()
    }

    /// Raw sensor orientation of the active camera: `true` when frames arrive
    /// in portrait shape (no 90° rotation needed), `false` for landscape
    /// sensors, `nil` before the first frame of the current side arrives.
    func rawSensorIsPortrait() -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return hasSensorFrame ? rawSensorIsPortrait : nil
    }

    /// Orientation to display a raw frame upright for the viewfinder and the
    /// live film strip. Back cameras deliver landscape buffers that need a
    /// 90° clockwise rotation (`.right`). Front cameras are mirrored like the
    /// system selfie preview: landscape buffers rotate 90° the other way and
    /// mirror (`.leftMirrored`), portrait buffers only mirror (`.upMirrored`).
    static func displayOrientation(front: Bool, rawPortrait: Bool) -> CGImagePropertyOrientation {
        switch (front, rawPortrait) {
        case (true, true): return .upMirrored
        case (true, false): return .leftMirrored
        case (false, true): return .up
        case (false, false): return .right
        }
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
