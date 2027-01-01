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
///   4. fuse per pixel in linear light into scene radiance relative to the
///      base exposure: the -2 EV frame carries highlights where the base
///      nears clipping, the +2 EV frame carries shadows near the base's noise
///      floor, the base frame carries everything in between (moving tiles
///      from step 3 fall back to the base);
///   5. tone map the radiance through a smooth rational shoulder anchored at
///      zero: black stays black (no additive lift, so the frame never gets a
///      grey veil), low mids open up, and highlights roll off into 0.78–0.95
///      instead of clipping at 1.0 — the recovered -2 EV headroom becomes
///      visible gradation where the single frame was blown out;
///   6. add a small, tight local-contrast pass (unsharp on the tone-mapped
///      image) so the opened shadows and rolled highlights keep their bite.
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
        let toned = fused.cropped(to: extent)
        return HDRFusionResult(image: localContrast(toned, extent: extent), baseFrameIndex: baseIndex)
    }

    // MARK: - Kernels

    /// Fuses the three linear-light bracket frames into scene radiance
    /// (relative to the base exposure) and tone maps it to display-referred
    /// linear sRGB.
    ///
    /// Weighting (v1.0.39): the previous fusion preferred gamma mid-grey in
    /// every frame, which reconstructed radiance ≈ base almost everywhere and
    /// only added a small additive-looking shadow lift plus a slight top-end
    /// compression — visually a flat, hazy frame with no HDR gain. Now each
    /// frame only contributes where it is the most trustworthy one:
    ///   - base (0 EV): confidence = unclipped and above its noise floor;
    ///   - −2 EV (×4 to base scale): used when the base approaches clipping;
    ///   - +2 EV (×0.25): used when the base sits near its noise floor.
    /// Moving tiles (`motion` → 1 from the tile NCC mask) drop the outer
    /// frames and stay on the base exposure so nothing ghosts.
    ///
    /// Samples outside a translation-aligned frame come back transparent
    /// (`a == 0`): those frames are ignored per pixel, so the shifted frame
    /// edges can never darken the border of the result.
    ///
    /// Tone map: `(h + 4.1 h²) / (1 + 1.36 h + 4.18 h²)` — anchored at 0 with
    /// slope 1 (F(0) = 0, no lifted black / grey veil), lifts low mids, and
    /// approaches ~0.98 asymptotically: h = 1 → 0.78, h = 2 → 0.90, h = 4 →
    /// 0.95, so the −2 EV frame's highlight headroom shows up as gradation
    /// where the base frame clipped at 1.0.
    private static let fuseKernel: CIColorKernel? = {
        let source = """
        kernel vec4 hdrFuse(__sample lo, __sample mid, __sample hi, __sample motion) {
            // Linear-light RGB of the -2 EV, 0 EV and +2 EV frames. Samples
            // outside a (shifted) frame are transparent: ignore that frame.
            float inA = step(0.5, lo.a);
            float inB = step(0.5, mid.a);
            float inC = step(0.5, hi.a);
            vec3 a = max(lo.rgb, 0.0) * inA;
            vec3 b = max(mid.rgb, 0.0) * inB;
            vec3 c = max(hi.rgb, 0.0) * inC;

            vec3 lw = vec3(0.2126, 0.7152, 0.0722);
            float maxA = max(a.r, max(a.g, a.b));
            float maxB = max(b.r, max(b.g, b.b));
            float maxC = max(c.r, max(c.g, c.b));
            float ga = pow(clamp(dot(a, lw), 0.0, 1.0), 0.4545);
            float gb = pow(clamp(dot(b, lw), 0.0, 1.0), 0.4545);
            float gc = pow(clamp(dot(c, lw), 0.0, 1.0), 0.4545);

            // Confidence: 1 while a frame is unclipped and clearly above its
            // noise floor, 0 when clipped (smoothstep to 0.94..0.995) or
            // nearly black.
            float confA = inA * (1.0 - smoothstep(0.94, 0.995, maxA)) * smoothstep(0.02, 0.065, ga);
            float confB = inB * (1.0 - smoothstep(0.94, 0.995, maxB)) * smoothstep(0.015, 0.06, gb);
            float confC = inC * (1.0 - smoothstep(0.94, 0.995, maxC)) * smoothstep(0.02, 0.065, gc);

            // Moving tiles (motion -> 1) stay on the base exposure only.
            float m = clamp(motion.r, 0.0, 1.0);

            // -2 EV protects highlights once the base nears clipping;
            // +2 EV recovers shadows near the base's noise floor.
            float wa = 1.25 * smoothstep(0.76, 0.92, gb) * confA * (1.0 - m);
            float wc = 1.25 * (1.0 - smoothstep(0.13, 0.36, gb)) * confC * (1.0 - m);
            float wb = confB + m;

            float sum = wa + wb + wc;
            // Scene radiance relative to base exposure: -2 EV x4, +2 EV x0.25.
            vec3 h = (a * 4.0 * wa + b * wb + c * 0.25 * wc) / max(sum, 0.0001);
            if (sum < 0.001) {
                // Every frame clipped (e.g. a specular glint): keep the
                // darkest frame's headroom rather than dropping to black
                // (falls back to the base value if that frame is absent there).
                h = (inA > 0.5) ? a * 4.0 : b;
            }

            // Anchored tone map: black -> black, mids lifted, smooth shoulder.
            vec3 h2 = h * h;
            vec3 mapped = (h + 4.1 * h2) / (1.0 + 1.36 * h + 4.18 * h2);
            return vec4(clamp(mapped, 0.0, 1.0), 1.0);
        }
        """
        return CIColorKernel(source: source)
    }()

    /// Small, tight unsharp pass on the tone-mapped image (radius ~0.8 % of
    /// the short edge, 15 % strength). Adds the crispness an HDR tonal
    /// expansion needs without the wide-radius halos a large clarity kernel
    /// would leave around high-contrast edges.
    private static let detailKernel: CIColorKernel? = {
        let source = """
        kernel vec4 hdrDetail(__sample tone, __sample blur) {
            vec3 d = tone.rgb - blur.rgb;
            return vec4(clamp(tone.rgb + 0.15 * d, 0.0, 1.0), 1.0);
        }
        """
        return CIColorKernel(source: source)
    }()

    /// Applies the local-contrast pass (returns the input if it can't run).
    private static func localContrast(_ image: CIImage, extent: CGRect) -> CIImage {
        guard let detailKernel else { return image }
        let radius = max(4, min(extent.width, extent.height) * 0.008)
        let blurred = image
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: extent)
        guard let enhanced = detailKernel.apply(extent: extent, arguments: [image, blurred]) else {
            return image
        }
        return enhanced.cropped(to: extent)
    }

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
