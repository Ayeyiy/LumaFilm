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
        let lens: LensProfile?
        /// Optional subject protection map (1 = person/subject kept sharp,
        /// 0 = background allowed to swirl), estimated off the main thread.
        let subjectMask: SubjectMask?
        let generation: UInt64
    }

    private let lock = NSLock()
    private var latestBuffer: CVPixelBuffer?
    private var orientation: CGImagePropertyOrientation = .right
    /// Camera side of the frames currently flowing through the store.
    private var isFrontCamera = false
    /// Whether the front-camera preview is mirrored like a mirror (default,
    /// matching the selfie look). Off shows the front feed unmirrored.
    private var mirrorFrontCamera = true
    /// Whether the raw buffers of the active camera arrive in portrait shape.
    /// Old iPhones mount every sensor in landscape (buffers are wide), while
    /// the iPhone 17 / Air / 17 Pro Center Stage front camera has a portrait
    /// square sensor (buffers are tall or square) and needs no 90° rotation.
    private var rawSensorPortrait = false
    private var hasSensorFrame = false
    /// Sampled raw RGB mean of an occasional camera frame (0…255), used by the
    /// diagnostics line in Settings to show what the sensor feed looks like
    /// before the film pipeline touches it.
    private var lastFrameMean: (r: Int, g: Int, b: Int)?
    private var settings: LookSettings = .cameraDefault
    private var cubes = ResolvedCubes()
    private var lens: LensProfile?
    private var subjectMask: SubjectMask?
    /// Bumped whenever the displayed frame or its look can have changed, so
    /// the viewfinder and the film strip only redraw on genuinely new input.
    private var generation: UInt64 = 0

    func submit(_ buffer: CVPixelBuffer) {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let portraitRaw = height >= width
        lock.lock()
        rawSensorPortrait = portraitRaw
        hasSensorFrame = true
        let nextOrientation = Self.displayOrientation(
            front: isFrontCamera,
            rawPortrait: portraitRaw,
            mirrorFront: mirrorFrontCamera
        )
        if orientation != nextOrientation {
            orientation = nextOrientation
        }
        latestBuffer = buffer
        generation &+= 1
        let currentGeneration = generation
        lock.unlock()

        // Every 24th frame, sample the raw BGRA feed (16×16 grid) so Settings
        // can report whether the camera buffers arrive as bright display-encoded
        // values or as dark linear values.
        if currentGeneration % 24 == 1, let mean = Self.sampledMeanRGB(buffer) {
            lock.lock()
            lastFrameMean = mean
            lock.unlock()
        }
    }

    /// Raw RGB mean of the most recently sampled camera frame (0…255).
    func lastFrameMeanRGB() -> (r: Int, g: Int, b: Int)? {
        lock.lock()
        defer { lock.unlock() }
        return lastFrameMean
    }

    /// Reads a sparse 16×16 grid of BGRA pixels and returns their mean RGB.
    private static func sampledMeanRGB(_ buffer: CVPixelBuffer) -> (r: Int, g: Int, b: Int)? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0 else { return nil }
        let pointer = base.assumingMemoryBound(to: UInt8.self)
        let stepX = max(1, width / 16)
        let stepY = max(1, height / 16)
        var sumR = 0, sumG = 0, sumB = 0, count = 0
        var y = 0
        while y < height {
            let row = pointer + y * bytesPerRow
            var x = 0
            while x < width {
                let offset = x * 4
                sumB += Int(row[offset])
                sumG += Int(row[offset + 1])
                sumR += Int(row[offset + 2])
                count += 1
                x += stepX
            }
            y += stepY
        }
        guard count > 0 else { return nil }
        return (sumR / count, sumG / count, sumB / count)
    }

    func update(settings: LookSettings, cubes: ResolvedCubes) {
        lock.lock()
        self.settings = settings
        self.cubes = cubes
        generation &+= 1
        lock.unlock()
    }

    /// Pushes the selected lens profile into the preview feed (nil = standard).
    ///
    /// The subject protection mask only belongs to an optical lens with swirl;
    /// without one (LUT-only / standard lens) the viewfinder runs in the plain
    /// film mode and any mask must be dropped.
    func updateLens(_ lens: LensProfile?) {
        lock.lock()
        if lens?.id != self.lens?.id {
            self.lens = lens
            if lens?.swirl ?? 0 <= 0.001 {
                subjectMask = nil
            }
            generation &+= 1
        }
        lock.unlock()
    }

    /// Publishes the latest subject protection mask (nil = no subject), so the
    /// viewfinder keeps detected people out of the swirl bokeh.
    func updateSubjectMask(_ mask: SubjectMask?) {
        lock.lock()
        if subjectMask != mask {
            subjectMask = mask
            generation &+= 1
        }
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
            subjectMask = nil
            orientation = Self.displayOrientation(front: front, rawPortrait: false, mirrorFront: mirrorFrontCamera)
            generation &+= 1
        }
        lock.unlock()
    }

    /// Turns the front-camera mirror on/off. Takes effect immediately when the
    /// front camera is active (the next frame is drawn with the new
    /// orientation).
    func updateMirrorFront(_ enabled: Bool) {
        lock.lock()
        guard mirrorFrontCamera != enabled else {
            lock.unlock()
            return
        }
        mirrorFrontCamera = enabled
        if isFrontCamera {
            let portrait = hasSensorFrame ? rawSensorPortrait : false
            orientation = Self.displayOrientation(front: true, rawPortrait: portrait, mirrorFront: enabled)
            generation &+= 1
        }
        lock.unlock()
    }

    /// Current front-mirror state (used by tap-to-focus / subject-box maths).
    var mirrorFrontEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return mirrorFrontCamera
    }

    /// Raw sensor orientation of the active camera: `true` when frames arrive
    /// in portrait shape (no 90° rotation needed), `false` for landscape
    /// sensors, `nil` before the first frame of the current side arrives.
    func rawSensorIsPortrait() -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return hasSensorFrame ? rawSensorPortrait : nil
    }

    /// Orientation to display a raw frame upright for the viewfinder and the
    /// live film strip. Back cameras deliver landscape buffers that need a
    /// 90° clockwise rotation (`.right`). Front cameras are mirrored like the
    /// system selfie preview: landscape buffers rotate 90° the other way and
    /// mirror (`.leftMirrored`), portrait buffers only mirror (`.upMirrored`).
    static func displayOrientation(
        front: Bool,
        rawPortrait: Bool,
        mirrorFront: Bool = true
    ) -> CGImagePropertyOrientation {
        switch (front, rawPortrait) {
        case (true, true): return mirrorFront ? .upMirrored : .up
        case (true, false): return mirrorFront ? .leftMirrored : .left
        case (false, true): return .up
        case (false, false): return .right
        }
    }

    func snapshot() -> Snapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let buffer = latestBuffer else { return nil }
        return Snapshot(buffer: buffer, settings: settings, cubes: cubes,
                        orientation: orientation, lens: lens, subjectMask: subjectMask,
                        generation: generation)
    }

    func clear() {
        lock.lock()
        latestBuffer = nil
        subjectMask = nil
        lock.unlock()
    }
}
