import CoreImage
import Foundation
import Vision

/// Result of fusing an exposure bracket into a single display-referred frame.
struct HDRFusionResult {
    /// Fused image as produced in the dedicated linear-light HDR context
    /// (extended linear sRGB values). `RenderService.fuseHDR` encodes it to a
    /// tagged sRGB CGImage before handing it to the gamma-encoded sRGB film
    /// pipeline.
    let image: CIImage
    /// Index (into the input array) of the base 0 EV frame, used when the user
    /// also keeps the untouched capture alongside the HDR render.
    let baseFrameIndex: Int
}

/// In-app HDR: merges a three-frame auto-exposure bracket (-2 / 0 / +2 EV)
/// into one image with lifted shadows and recovered highlight headroom.
///
/// Pipeline:
///   1. decode each bracketed frame (HEIC / JPEG) to a Core Image image;
///   2. order the frames by mean luminance (darkest → brightest) so the fuse
///      kernel always receives the expected exposures regardless of callback
///      arrival order;
///   3. register the outer frames against the base frame with Vision's
///      translational registration (corrects small hand-held drift, clamped
///      so a failed registration can never shift a frame off-screen);
///   4. fuse per pixel in linear light: weight each frame by how well exposed
///      it is (gamma mid-grey peak, clipped highlights and black noise
///      penalised), normalise to base-exposure scene radiance, then apply a
///      filmic shoulder + gentle shadow lift.
enum HDRFusion {
    /// Exposure offsets (EV) requested from `AVCapturePhotoBracketSettings`.
    static let bracketBiases: [Float] = [-2, 0, 2]

    // MARK: - Public entry

    static func fuse(_ frames: [Data], context: CIContext) -> HDRFusionResult? {
        let decoded = frames.compactMap { RenderService.decode(data: $0) }
        guard decoded.count == 3 else { return nil }

        // Order by mean display luminance; ties keep arrival order (the photo
        // output delivers bracket frames in bracket order).
        let means = decoded.map { meanLuminance($0, context: context) }
        let orderedIndices = decoded.indices.sorted { lhs, rhs in
            if abs(means[lhs] - means[rhs]) > 0.004 { return means[lhs] < means[rhs] }
            return lhs < rhs
        }
        let sorted = orderedIndices.map { decoded[$0] }
        let baseIndex = orderedIndices[1]
        let base = sorted[1]
        let extent = base.extent
        guard extent.width > 1, extent.height > 1 else { return nil }

        let lo = align(sorted[0], to: base, context: context)
        let hi = align(sorted[2], to: base, context: context)

        guard let kernel = fuseKernel,
              let fused = kernel.apply(extent: extent, arguments: [lo, base, hi]) else {
            return nil
        }
        return HDRFusionResult(image: fused.cropped(to: extent), baseFrameIndex: baseIndex)
    }

    // MARK: - Kernel

    private static let fuseKernel: CIColorKernel? = {
        let source = """
        kernel vec4 hdrFuse(__sample lo, __sample mid, __sample hi) {
            // Linear-light RGB of the -2 EV, 0 EV and +2 EV frames.
            vec3 a = vec3(max(lo.r, 0.0), max(lo.g, 0.0), max(lo.b, 0.0));
            vec3 b = vec3(max(mid.r, 0.0), max(mid.g, 0.0), max(mid.b, 0.0));
            vec3 c = vec3(max(hi.r, 0.0), max(hi.g, 0.0), max(hi.b, 0.0));

            vec3 weights = vec3(0.2126, 0.7152, 0.0722);
            float va = pow(clamp(dot(a, weights), 0.0, 1.0), 0.4545);
            float vb = pow(clamp(dot(b, weights), 0.0, 1.0), 0.4545);
            float vc = pow(clamp(dot(c, weights), 0.0, 1.0), 0.4545);

            // Well-exposedness: peak at gamma mid-grey (0.5).
            float wa = exp(-((va - 0.5) * (va - 0.5)) / 0.08);
            float wb = exp(-((vb - 0.5) * (vb - 0.5)) / 0.08);
            float wc = exp(-((vc - 0.5) * (vc - 0.5)) / 0.08);

            // Penalise clipped highlights and near-black (noise) pixels.
            float clipA = step(0.985, max(a.r, max(a.g, a.b)));
            float clipB = step(0.985, max(b.r, max(b.g, b.b)));
            float clipC = step(0.985, max(c.r, max(c.g, c.b)));
            wa = wa * (1.0 - 0.97 * clipA) * smoothstep(0.0, 0.05, va);
            wb = wb * (1.0 - 0.97 * clipB) * smoothstep(0.0, 0.05, vb);
            wc = wc * (1.0 - 0.97 * clipC) * smoothstep(0.0, 0.05, vc);

            float sum = wa + wb + wc;

            // Scene radiance relative to base exposure: -2 EV x4, +2 EV x0.25.
            vec3 radiance = a * 4.0 * wa + b * wb + c * 0.25 * wc;
            vec3 h = radiance / max(sum, 0.0001);
            if (sum < 0.0001) {
                // Everything clipped: keep the darkest frame's headroom.
                h = a * 4.0;
            }

            // Filmic shoulder: identity below 0.8, smooth roll-off to ~1.0 for
            // radiance up to 4.0 (recovered highlight headroom from -2 EV).
            vec3 cap = vec3(0.8, 0.8, 0.8);
            vec3 one = vec3(1.0, 1.0, 1.0);
            vec3 zero = vec3(0.0, 0.0, 0.0);
            vec3 over = max(h - cap, zero);
            vec3 ld = min(h, cap) + 0.2 * (one - exp(-over * 0.9));

            // Gentle shadow lift for the HDR look.
            ld = pow(max(ld, zero), vec3(0.94, 0.94, 0.94));
            return vec4(ld, 1.0);
        }
        """
        return CIColorKernel(source: source)
    }()

    // MARK: - Helpers

    /// Mean display luminance in [0, 1] used only to order the bracket frames.
    private static func meanLuminance(_ image: CIImage, context: CIContext) -> Float {
        guard let filter = CIFilter(name: "CIAreaAverage") else { return 0 }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: image.extent), forKey: kCIInputExtentKey)
        guard let output = filter.outputImage else { return 0 }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            output,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return (Float(pixel[0]) * 0.2126 + Float(pixel[1]) * 0.7152 + Float(pixel[2]) * 0.0722) / 255.0
    }

    /// Translational alignment of `image` onto `reference` with Vision.
    /// Registration runs on ~900 px thumbnails; the resulting translation is
    /// scaled back to full resolution and clamped to 5 % of the frame. Any
    /// failure (or a negligible shift) returns the original image untouched.
    private static func align(_ image: CIImage, to reference: CIImage, context: CIContext) -> CIImage {
        let extent = image.extent
        guard extent.width > 16, extent.height > 16 else { return image }
        let scale = max(1.0, extent.width / 900.0)
        let downParams: [String: Any] = [
            "inputScale": 1.0 / scale,
            "inputAspectRatio": 1.0,
        ]
        let smallMoving = image.applyingFilter("CILanczosScaleTransform", parameters: downParams)
        let smallRef = reference.applyingFilter("CILanczosScaleTransform", parameters: downParams)
        guard let movingCG = context.createCGImage(smallMoving, from: smallMoving.extent),
              let refCG = context.createCGImage(smallRef, from: smallRef.extent) else {
            return image
        }
        let request = VNTranslationalImageRegistrationRequest(
            targetedCGImage: refCG,
            options: [:],
            completionHandler: nil
        )
        let handler = VNImageRequestHandler(cgImage: movingCG, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return image
        }
        guard let observation = request.results?.first as? VNImageTranslationAlignmentObservation else {
            return image
        }
        let transform = observation.alignmentTransform
        let dx = transform.tx * scale
        let dy = transform.ty * scale
        let maxShiftX = extent.width * 0.05
        let maxShiftY = extent.height * 0.05
        guard abs(dx) <= maxShiftX, abs(dy) <= maxShiftY else { return image }
        guard abs(dx) >= 0.5 || abs(dy) >= 0.5 else { return image }
        return image.transformed(by: CGAffineTransform(translationX: dx, y: dy))
    }
}
