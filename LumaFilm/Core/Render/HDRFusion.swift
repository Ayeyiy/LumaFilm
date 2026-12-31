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

        // Tile-level local motion mask: where an outer frame no longer matches
        // the base frame's structure after the global alignment, the kernel
        // falls back to the base exposure there and moving content never ghosts.
        let maskImage = localMotionMask(lo: lo, base: base, hi: hi, extent: extent, context: context)
        let motion = maskImage ?? CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1)).cropped(to: extent)

        guard let kernel = fuseKernel,
              let fused = kernel.apply(extent: extent, arguments: [lo, base, hi, motion]) else {
            return nil
        }
        return HDRFusionResult(image: fused.cropped(to: extent), baseFrameIndex: baseIndex)
    }

    // MARK: - Kernel

    private static let fuseKernel: CIColorKernel? = {
        let source = """
        kernel vec4 hdrFuse(__sample lo, __sample mid, __sample hi, __sample motion) {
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

            // Local motion: where the outer frames no longer match the base
            // frame's structure (mask -> 1) only the base exposure is used,
            // so moving content (people, leaves, hands) never ghosts.
            float m = clamp(motion.r, 0.0, 1.0);
            wa = wa * (1.0 - m);
            wc = wc * (1.0 - m);
            wb = wb * (1.0 - m) + m;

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

    /// Tile-level local motion mask.
    ///
    /// The translational registration above only corrects camera drift. To
    /// avoid ghosting from independently moving scene content, the three
    /// aligned frames are compared on a ~256 px proxy: for every 16×16 proxy
    /// tile the zero-mean normalised cross-correlation (NCC) between the base
    /// frame and each outer frame is measured; tiles that disagree
    /// structurally get a mask value toward 1 and the fuse kernel then uses
    /// the base exposure for them only.
    private static func localMotionMask(
        lo: CIImage,
        base: CIImage,
        hi: CIImage,
        extent: CGRect,
        context: CIContext
    ) -> CIImage? {
        let proxyWidth = 256
        let scale = CGFloat(proxyWidth) / max(extent.width, 1)
        let proxyHeight = max(1, Int((extent.height * scale).rounded()))
        let rect = CGRect(x: 0, y: 0, width: CGFloat(proxyWidth), height: CGFloat(proxyHeight))
        guard let pxLo = renderProxy(lo, scale: scale, rect: rect, context: context),
              let pxBase = renderProxy(base, scale: scale, rect: rect, context: context),
              let pxHi = renderProxy(hi, scale: scale, rect: rect, context: context) else {
            return nil
        }
        let lumLo = luminance(pxLo, width: proxyWidth, height: proxyHeight)
        let lumBase = luminance(pxBase, width: proxyWidth, height: proxyHeight)
        let lumHi = luminance(pxHi, width: proxyWidth, height: proxyHeight)

        let tile = 16
        let tilesX = (proxyWidth + tile - 1) / tile
        let tilesY = (proxyHeight + tile - 1) / tile
        var mask = [UInt8](repeating: 0, count: proxyWidth * proxyHeight * 4)
        var sample = [Float](repeating: 0, count: tile * tile)
        var ref = [Float](repeating: 0, count: tile * tile)

        for ty in 0..<tilesY {
            for tx in 0..<tilesX {
                let x0 = tx * tile, y0 = ty * tile
                let x1 = min(x0 + tile, proxyWidth), y1 = min(y0 + tile, proxyHeight)
                let count = (x1 - x0) * (y1 - y0)
                guard count >= 16 else { continue }
                var n = 0
                for y in y0..<y1 {
                    let row = y * proxyWidth
                    for x in x0..<x1 {
                        ref[n] = lumBase[row + x]
                        n += 1
                    }
                }
                // NCC of one outer frame's luma against the base luma in this
                // tile. Flat tiles carry no structure to compare -> treated as
                // still (correlation 1).
                func correlation(_ lum: [Float]) -> Float {
                    var k = 0
                    for y in y0..<y1 {
                        let row = y * proxyWidth
                        for x in x0..<x1 {
                            sample[k] = lum[row + x]
                            k += 1
                        }
                    }
                    var meanA: Float = 0, meanB: Float = 0
                    for i in 0..<n { meanA += sample[i]; meanB += ref[i] }
                    meanA /= Float(n)
                    meanB /= Float(n)
                    var cov: Float = 0, varA: Float = 0, varB: Float = 0
                    for i in 0..<n {
                        let da = sample[i] - meanA
                        let db = ref[i] - meanB
                        cov += da * db
                        varA += da * da
                        varB += db * db
                    }
                    guard varA > 0.0005 * Float(n), varB > 0.0005 * Float(n) else { return 1 }
                    return cov / sqrt(varA * varB)
                }
                let corr = min(correlation(lumLo), correlation(lumHi))
                let motion = max(0, min(1, (0.88 - corr) / 0.30))
                let byte = srgbEncodeByte(motion)
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        let o = (y * proxyWidth + x) * 4
                        mask[o] = byte
                        mask[o + 1] = byte
                        mask[o + 2] = byte
                        mask[o + 3] = 255
                    }
                }
            }
        }

        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(mask) as CFData),
              let cg = CGImage(
                width: proxyWidth,
                height: proxyHeight,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: proxyWidth * 4,
                space: sRGB,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }

        let sx = extent.width / CGFloat(proxyWidth)
        let sy = extent.height / CGFloat(proxyHeight)
        let toExtent = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: extent.minX, ty: extent.minY)
        let upscaled = CIImage(cgImage: cg).transformed(by: toExtent)
        // Soften the 16 px tile grid: radius ~0.6 of a tile in full-res pixels.
        let blur = Double(CGFloat(tile) / max(scale, 0.0001) * 0.6)
        return upscaled
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": blur])
            .cropped(to: extent)
    }

    /// Renders `image` scaled by `scale` into a tightly packed RGBA8 sRGB
    /// bitmap of `rect.size` (rows = rect.height, width = rect.width).
    private static func renderProxy(
        _ image: CIImage,
        scale: CGFloat,
        rect: CGRect,
        context: CIContext
    ) -> [UInt8]? {
        let w = Int(rect.width), h = Int(rect.height)
        guard w > 0, h > 0, let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            guard let p = raw.baseAddress else { return }
            context.render(scaled, toBitmap: p, rowBytes: w * 4, bounds: rect, format: .RGBA8, colorSpace: sRGB)
        }
        return bytes
    }

    private static func luminance(_ rgba: [UInt8], width: Int, height: Int) -> [Float] {
        var out = [Float](repeating: 0, count: width * height)
        for i in 0..<(width * height) {
            let o = i * 4
            out[i] = (0.2126 * Float(rgba[o]) + 0.7152 * Float(rgba[o + 1]) + 0.0722 * Float(rgba[o + 2])) / 255
        }
        return out
    }

    /// Encodes a 0...1 value into an sRGB-encoded byte, so a mask CGImage
    /// tagged sRGB comes back as the same linear value inside the kernel.
    private static func srgbEncodeByte(_ value: Float) -> UInt8 {
        let c = max(0, min(1, value))
        let s = c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
        return UInt8(max(0, min(255, (s * 255).rounded())))
    }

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
