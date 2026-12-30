import CoreVideo
import Foundation

/// Thread-safe hand-off between the capture pipeline and the Metal viewfinder.
///
/// The video data output delegate only stores the newest pixel buffer (via
/// `submit`), the camera UI pushes the active look (via `update`), and the
/// MTKView delegate pulls a consistent snapshot once per display frame.
final class PreviewFrameStore: @unchecked Sendable {
    struct Snapshot {
        let buffer: CVPixelBuffer
        let settings: LookSettings
        let cubes: ResolvedCubes
    }

    private let lock = NSLock()
    private var latestBuffer: CVPixelBuffer?
    private var settings: LookSettings = .cameraDefault
    private var cubes = ResolvedCubes()

    func submit(_ buffer: CVPixelBuffer) {
        lock.lock()
        latestBuffer = buffer
        lock.unlock()
    }

    func update(settings: LookSettings, cubes: ResolvedCubes) {
        lock.lock()
        self.settings = settings
        self.cubes = cubes
        lock.unlock()
    }

    func snapshot() -> Snapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let buffer = latestBuffer else { return nil }
        return Snapshot(buffer: buffer, settings: settings, cubes: cubes)
    }

    /// Strong reference to the newest camera frame, used by the live film-strip
    /// thumbnails. Retaining the buffer keeps the capture pool from recycling
    /// it while the strip renders from it.
    func latestFrame() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return latestBuffer
    }

    func clear() {
        lock.lock()
        latestBuffer = nil
        lock.unlock()
    }
}
