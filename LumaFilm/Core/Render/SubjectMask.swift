import CoreImage
import CoreVideo
import Foundation
import QuartzCore
import Vision

/// Low-resolution "subject protection" map in the oriented, geometry-applied
/// frame space: 1 = main subject (keep sharp, no swirl), 0 = background.
struct SubjectMask: Sendable, Equatable {
    let width: Int
    let height: Int
    let values: [Float]
}

/// Estimates the subject mask with Vision's person segmentation (on-device
/// neural engine). Used to keep people out of the swirl bokeh: protected
/// pixels do not swirl, the background around them still does — the vintage
/// lens' "sharp subject, spinning background" split without giving up the
/// seamless triple camera / 48 MP ProRAW stack.
enum SubjectMaskEstimator {
    /// Long edge of the small image handed to Vision.
    private static let workingEdge: CGFloat = 288

    /// Runs person segmentation on `image` (already oriented + geometry
    /// applied) and returns a small feathered grid mask, or nil when no
    /// person is found / Vision fails.
    static func estimate(from image: CIImage, context: CIContext) -> SubjectMask? {
        let extent = image.extent.integral
        guard extent.width >= 8, extent.height >= 8 else { return nil }
        let longest = max(extent.width, extent.height)
        let scale = min(1, workingEdge / longest)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(scaled, from: scaled.extent.integral) else { return nil }

        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first else { return nil }
        guard let mask = gridMask(from: observation.pixelBuffer) else { return nil }
        guard let peak = mask.values.max(), peak > 0.05 else { return nil }
        return mask
    }

    /// Downsamples a OneComponent8 mask pixel buffer to a small grid.
    private static func gridMask(from buffer: CVPixelBuffer) -> SubjectMask? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0 else { return nil }
        let gridWidth: Int
        let gridHeight: Int
        if width >= height {
            gridWidth = 48
            gridHeight = max(8, Int((48.0 * Double(height) / Double(width)).rounded()))
        } else {
            gridHeight = 48
            gridWidth = max(8, Int((48.0 * Double(width) / Double(height)).rounded()))
        }
        let pointer = base.assumingMemoryBound(to: UInt8.self)
        var values = [Float](repeating: 0, count: gridWidth * gridHeight)
        for gy in 0..<gridHeight {
            let sy = min(height - 1, Int((Double(gy) + 0.5) / Double(gridHeight) * Double(height)))
            let row = pointer + sy * rowBytes
            for gx in 0..<gridWidth {
                let sx = min(width - 1, Int((Double(gx) + 0.5) / Double(gridWidth) * Double(width)))
                values[gy * gridWidth + gx] = Float(row[sx]) * (1.0 / 255.0)
            }
        }
        return SubjectMask(width: gridWidth, height: gridHeight, values: values)
    }

    /// Bilinear lookup of `mask` at normalised display coordinates (u right,
    /// v down), clamped to the edges. Shared by the CPU lens pass.
    static func sample(_ mask: SubjectMask, u: Float, v: Float) -> Float {
        let gw = mask.width
        let gh = mask.height
        guard gw > 0, gh > 0, mask.values.count == gw * gh else { return 0 }
        let cu = min(max(u, 0), 1)
        let cv = min(max(v, 0), 1)
        let fx = cu * Float(gw) - 0.5
        let fy = cv * Float(gh) - 0.5
        let x0 = Int(fx.rounded(.down))
        let y0 = Int(fy.rounded(.down))
        let tx = fx - Float(x0)
        let ty = fy - Float(y0)
        let xa = x0 < 0 ? 0 : (x0 >= gw ? gw - 1 : x0)
        let xb = x0 + 1 < 0 ? 0 : (x0 + 1 >= gw ? gw - 1 : x0 + 1)
        let ya = y0 < 0 ? 0 : (y0 >= gh ? gh - 1 : y0)
        let yb = y0 + 1 < 0 ? 0 : (y0 + 1 >= gh ? gh - 1 : y0 + 1)
        let p00 = mask.values[ya * gw + xa]
        let p10 = mask.values[ya * gw + xb]
        let p01 = mask.values[yb * gw + xa]
        let p11 = mask.values[yb * gw + xb]
        let top = p00 + (p10 - p00) * tx
        let bottom = p01 + (p11 - p01) * tx
        return top + (bottom - top) * ty
    }
}

/// Runs the subject mask estimation for the live viewfinder on a background
/// queue, throttled (a few times per second), with temporal smoothing so the
/// swirl/clear boundary does not flicker. Publishes into `PreviewFrameStore`.
final class SubjectMaskTracker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.lumafilm.subjectmask", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false
    private var lastSubmit: CFTimeInterval = 0
    private var smoothed: [Float] = []
    private var smoothedW = 0
    private var smoothedH = 0
    /// Minimum interval between two Vision runs.
    private let minInterval: CFTimeInterval = 0.12

    /// Called from the viewfinder draw loop (main thread). Applies the same
    /// geometry as the pipeline before handing the frame to Vision, so the
    /// mask lines up with the processed preview.
    func submit(source: CIImage, settings: LookSettings, store: PreviewFrameStore) {
        let now = CACurrentMediaTime()
        lock.lock()
        if busy || now - lastSubmit < minInterval {
            lock.unlock()
            return
        }
        busy = true
        lastSubmit = now
        lock.unlock()

        let framed = RenderPipeline.applyGeometry(RenderPipeline.normalize(source), settings: settings)
        queue.async { [weak self] in
            guard let self else { return }
            let fresh = SubjectMaskEstimator.estimate(from: framed, context: RenderService.shared.srgbContext)
            let published = self.blend(fresh)
            store.updateSubjectMask(published)
            self.lock.lock()
            self.busy = false
            self.lock.unlock()
        }
    }

    /// Drops the temporal smoothing state (called when the swirl lens is
    /// deselected, so a stale mask never leaks into LUT-only shooting).
    func reset() {
        lock.lock()
        smoothed = []
        smoothedW = 0
        smoothedH = 0
        lock.unlock()
    }

    /// Exponential smoothing between the previous and the new mask (same grid
    /// dimensions; falls back to the new mask when the shape changes).
    private func blend(_ freshMask: SubjectMask?) -> SubjectMask? {
        lock.lock()
        defer { lock.unlock() }
        guard let fresh = freshMask else {
            // No person in this frame: fade the protection out rather than
            // snapping it off (keeps the boundary calm for a moment).
            guard smoothedW > 0, smoothedH > 0, smoothed.count == smoothedW * smoothedH else { return nil }
            var stillOn = false
            for i in 0..<smoothed.count {
                smoothed[i] *= 0.6
                if smoothed[i] > 0.02 { stillOn = true }
            }
            if !stillOn {
                smoothed = []
                smoothedW = 0
                smoothedH = 0
                return nil
            }
            return SubjectMask(width: smoothedW, height: smoothedH, values: smoothed)
        }
        if smoothed.count == fresh.values.count, smoothedW == fresh.width, smoothedH == fresh.height {
            for i in 0..<smoothed.count {
                smoothed[i] = smoothed[i] * 0.45 + fresh.values[i] * 0.55
            }
        } else {
            smoothed = fresh.values
            smoothedW = fresh.width
            smoothedH = fresh.height
        }
        return SubjectMask(width: smoothedW, height: smoothedH, values: smoothed)
    }
}
