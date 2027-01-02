import CoreGraphics
import CoreImage
import Foundation

/// Applies the vintage-lens optical pass and/or a film 3D LUT on the CPU, in
/// the **sRGB-encoded display domain**.
///
/// Why this exists: the pipeline's working space is extended linear sRGB and
/// the film `.cube` tables are baked sRGB → sRGB. Every attempt to hand the
/// cube to the GPU went wrong on device (Core Image's `CIColorCube` colour
/// management in v1.0.8–v1.0.14, our own Metal 3D-texture preview pass in
/// v1.0.15–v1.0.17 and again in v1.0.49–v1.0.50, where the viewfinder came out
/// blank because Core Image and the custom pass shared one open command
/// buffer). A CPU lookup has no colour management, no texture sampling, no
/// shader, no command buffer and no fallback path — the maths is the exact
/// trilinear interpolation of the `.cube` definition, i.e. the same numbers as
/// the offline Python reference.
///
/// The vintage-lens optics (distortion, lateral CA, corner softness,
/// vignetting, veiling glare) run in the same byte pass when a lens profile is
/// supplied (`CPULens`), so the live viewfinder needs exactly one GPU → CPU
/// readback per frame and never touches custom Metal code. Stills try the GPU
/// lens pass first (`LensRenderer`, self-checked against `CPULens`); the CPU
/// path here is their automatic fallback.
///
/// Input / output are 8-bit sRGB-encoded bytes:
///
///   pre-LUT Core Image graph → `render(_:toBitmap:…)` (Core Image does the
///   linear → sRGB encode) → [lens optics] → trilinear lookup on those bytes,
///   mixed with the base by strength → sRGB-tagged `CGImage` → `CIImage` for
///   the post-LUT graph (Core Image decodes it back to its linear working
///   space as usual).
enum CPUColorLUT {

    /// Applies `lens` (optional, before the lookup) and `cube` (optional) to
    /// `image`, mixed by `intensity`.
    ///
    /// - Parameters:
    ///   - cube: `nil` = no film lookup (lens-only pass when `lens` is active).
    ///   - intensity: 0…1 blend between the ungraded and the LUT image.
    ///   - lens: vintage-lens profile applied on the same sRGB bytes before the
    ///     lookup; `nil` / inactive = untouched.
    ///   - lensMask: optional subject protection map for the swirl (1 = keep
    ///     sharp, 0 = background); only used when `lens` has swirl.
    /// - Returns: `image` untouched when neither stage is active, `nil` only
    ///   when the image cannot be materialised or the table is malformed.
    static func apply(
        _ image: CIImage,
        cube: CubeLUT?,
        intensity: Double,
        context: CIContext,
        lens: LensProfile? = nil,
        lensMask: SubjectMask? = nil
    ) -> CIImage? {
        let level = Float(min(max(intensity, 0), 1))
        let lensActive = lens?.isActive == true
        let cubeActive = cube != nil && level > 0.001
        guard lensActive || cubeActive else { return image }

        let extent = image.extent.integral
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        let width = Int(extent.width)
        let height = Int(extent.height)
        let normalized = image.transformed(by: CGAffineTransform(
            translationX: -extent.origin.x,
            y: -extent.origin.y
        ))
        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        // One render straight into our buffer: `render(_:toBitmap:…)` with
        // `CIFormat.RGBA8` writes R,G,B,A bytes (Core Image does the
        // linear -> sRGB encode into `sRGB`). This replaces the former
        // `createCGImage` + `CGContext.draw` round trip — two fewer full-frame
        // copies/allocations on every live-viewfinder frame.
        let bytesPerRow = width * 4
        let total = bytesPerRow * height
        let sourcePointer = UnsafeMutablePointer<UInt8>.allocate(capacity: total)
        defer { sourcePointer.deallocate() }
        context.render(
            normalized,
            toBitmap: sourcePointer,
            rowBytes: bytesPerRow,
            bounds: rect,
            format: .RGBA8,
            colorSpace: sRGB
        )

        // Optional vintage-lens optics on the same sRGB bytes, before the film
        // lookup. Freed when this call returns.
        var lensPointer: UnsafeMutablePointer<UInt8>?
        if lensActive, let lens {
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: total)
            lensPointer = buffer
            CPULens.apply(
                source: sourcePointer,
                destination: buffer,
                width: width,
                height: height,
                profile: lens,
                swirlGuard: lensMask
            )
        }
        defer { lensPointer?.deallocate() }
        let srcPointer: UnsafePointer<UInt8>
        if let lensPointer {
            srcPointer = UnsafePointer(lensPointer)
        } else {
            srcPointer = UnsafePointer(sourcePointer)
        }

        let output: NSMutableData
        if cubeActive, let cube {
            let n = cube.size
            let table = cube.rgb
            guard n >= 2, table.count == n * n * n * 3 else { return nil }
            let maxIndex = Float(n - 1)
            let scale = maxIndex / 255
            let keep = 1 - level
            let level255 = level * 255

            // Output is filled in place inside an NSMutableData that directly
            // backs the CGDataProvider — no extra 4-bytes-per-pixel `Data`
            // copy of the whole frame on every live preview tick.
            guard let data = NSMutableData(length: total) else { return nil }
            let bandCount = min(height, max(1, ProcessInfo.processInfo.activeProcessorCount * 2))
            table.withUnsafeBufferPointer { tbl in
                guard let tablePtr = tbl.baseAddress else { return }
                let srcPtr = srcPointer
                let dstPtr = data.mutableBytes.assumingMemoryBound(to: UInt8.self)
                DispatchQueue.concurrentPerform(iterations: bandCount) { band in
                    let yStart = band * height / bandCount
                    let yEnd = (band + 1) * height / bandCount
                    var i = yStart * bytesPerRow
                    let end = yEnd * bytesPerRow
                    let last = n - 1
                    while i < end {
                        let r8 = srcPtr[i]
                        let g8 = srcPtr[i + 1]
                        let b8 = srcPtr[i + 2]
                        let r = Float(r8) * scale
                        let g = Float(g8) * scale
                        let b = Float(b8) * scale
                        // scale keeps the scaled bytes inside 0...maxIndex, so
                        // no clamping is needed before the integer split.
                        let x0 = Int(r), y0 = Int(g), z0 = Int(b)
                        let fx = r - Float(x0), fy = g - Float(y0), fz = b - Float(z0)
                        let x1 = x0 < last ? x0 + 1 : last
                        let y1 = y0 < last ? y0 + 1 : last
                        let z1 = z0 < last ? z0 + 1 : last
                        let nn = n * n * 3
                        let row00 = z0 * nn + y0 * n * 3
                        let row10 = z0 * nn + y1 * n * 3
                        let row01 = z1 * nn + y0 * n * 3
                        let row11 = z1 * nn + y1 * n * 3
                        let o0 = x0 * 3, o1 = x1 * 3
                        let c000 = row00 + o0, c100 = row00 + o1
                        let c010 = row10 + o0, c110 = row10 + o1
                        let c001 = row01 + o0, c101 = row01 + o1
                        let c011 = row11 + o0, c111 = row11 + o1
                        func channel(_ offset: Int) -> Float {
                            let v000 = tablePtr[c000 + offset], v100 = tablePtr[c100 + offset]
                            let v010 = tablePtr[c010 + offset], v110 = tablePtr[c110 + offset]
                            let v001 = tablePtr[c001 + offset], v101 = tablePtr[c101 + offset]
                            let v011 = tablePtr[c011 + offset], v111 = tablePtr[c111 + offset]
                            let c00 = v000 + (v100 - v000) * fx
                            let c10 = v010 + (v110 - v010) * fx
                            let c01 = v001 + (v101 - v001) * fx
                            let c11 = v011 + (v111 - v011) * fx
                            let c0 = c00 + (c10 - c00) * fy
                            let c1 = c01 + (c11 - c01) * fy
                            return c0 + (c1 - c0) * fz
                        }
                        let gr = channel(0), gg = channel(1), gb = channel(2)
                        let rr = Float(r8) * keep + gr * level255 + 0.5
                        let ggv = Float(g8) * keep + gg * level255 + 0.5
                        let bb = Float(b8) * keep + gb * level255 + 0.5
                        dstPtr[i] = UInt8(min(max(rr, 0), 255))
                        dstPtr[i + 1] = UInt8(min(max(ggv, 0), 255))
                        dstPtr[i + 2] = UInt8(min(max(bb, 0), 255))
                        dstPtr[i + 3] = srcPtr[i + 3]
                        i += 4
                    }
                }
            }
            output = data
        } else {
            // Lens-only pass (e.g. 原片 + vintage lens): hand the lensed bytes
            // straight back as an opaque sRGB image.
            let data = NSMutableData(bytes: srcPointer, length: total)
            output = data
        }

        guard let provider = CGDataProvider(data: output as CFData),
              let out = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: sRGB,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else { return nil }
        return CIImage(cgImage: out)
    }

}

/// CPU implementation of the vintage-lens optical pass (`lumaLensFragment` +
/// `lumaSwirlFragment`).
///
/// Mirrors the two Metal shaders on sRGB-encoded bytes:
///
///   1. warp + lateral CA → sharp buffer, then a box mip chain (1/2, 1/4, …)
///   2. per pixel: field-curvature softness by sampling the mip chain at the
///      level matching the local blur radius (`lod = log2(max(1, 2*soft))`),
///      highlight swirl bokeh (bright points averaged over 9 taps along a
///      rotating arc with comet-like decaying weights and a 1.9x boost, mixed
///      in by luminance weight × (1 - subjectMask)), natural vignetting and
///      veiling glare
///
/// The mip chain replaces the old sparse-tap disc: a 12-tap golden-angle disc
/// left visible rosette / lattice ghosts on night point lights (the v1.0.53
/// "fabric weave" artefacts in stills), while a mip pyramid blurs smoothly.
///
/// Used by the live viewfinder (the preview path runs no custom Metal at all)
/// and as the fallback for stills when the GPU pass fails its self-check.
enum CPULens {

    /// Number of mip levels the blur chain needs for `softRadius` pixels.
    /// Mirrored by `LensRenderer` when sizing the GPU mip texture.
    static func mipLevelCount(softRadius: Float) -> Int {
        let needed = Int(log2(Double(max(2.0, 2.0 * softRadius)))) + 2
        return max(2, min(8, needed))
    }

    /// Applies `profile` to the RGBA8 sRGB bytes in `source`, writing RGBA8
    /// sRGB bytes to `destination` (alpha is passed through). The two buffers
    /// must not overlap and must hold `width * height * 4` bytes.
    ///
    /// `swirlGuard` (optional) is the subject protection map: where it reads
    /// 1 (detected person) the swirl mix weight is zero, so the subject stays
    /// sharp while the background around it still swirls.
    static func apply(
        source: UnsafePointer<UInt8>,
        destination: UnsafeMutablePointer<UInt8>,
        width: Int,
        height: Int,
        profile: LensProfile,
        swirlGuard: SubjectMask? = nil
    ) {
        guard width > 0, height > 0 else { return }
        let w = Float(width)
        let h = Float(height)
        let rowBytes = width * 4
        // Same parameter normalisation as the Metal shaders.
        let aspect = w / h
        let radiusNorm = 1.0 / (0.25 * (aspect * aspect + 1.0))
        let distortion = Float(profile.distortion)
        let chroma = Float(profile.chromaticAberration)
        let softRadius = Float(profile.edgeSoftness) * min(w, h)
        let vignette = Float(profile.vignette)
        let glare = Float(profile.veilingGlare)
        let swirl = Float(profile.swirl)
        let glareGain = 1.0 - 0.22 * glare
        let glareLift = 0.09 * glare
        let minDim = min(w, h)
        let bandCount = min(height, max(1, ProcessInfo.processInfo.activeProcessorCount * 2))

        // Mip chain: level 0 = sharp warped/CA image, each next level halves.
        // Cap to the levels a texture of this size could hold (same clamp as
        // LensRenderer) so CPU and GPU chains always agree.
        let maxByDim = Int(log2(Double(max(2, min(width, height))))) + 1
        let levelCount = max(2, min(mipLevelCount(softRadius: softRadius), maxByDim))
        var levelPtrs: [UnsafeMutablePointer<UInt8>] = []
        var levelW: [Int] = []
        var levelH: [Int] = []
        for k in 0..<levelCount {
            let lw = max(1, (width + (1 << k) - 1) >> k)
            let lh = max(1, (height + (1 << k) - 1) >> k)
            let pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: lw * lh * 4)
            levelPtrs.append(pointer)
            levelW.append(lw)
            levelH.append(lh)
        }
        defer {
            for pointer in levelPtrs { pointer.deallocate() }
        }

        // Stage 1: barrel distortion + lateral CA → mip level 0.
        DispatchQueue.concurrentPerform(iterations: bandCount) { band in
            let yStart = band * height / bandCount
            let yEnd = (band + 1) * height / bandCount
            let dst = levelPtrs[0]

            func bilinearChannel(_ u: Float, _ v: Float, _ channel: Int) -> Float {
                let cu = u < 0 ? 0 : (u > 1 ? 1 : u)
                let cv = v < 0 ? 0 : (v > 1 ? 1 : v)
                let fx = cu * w - 0.5
                let fy = cv * h - 0.5
                let x0 = Int(fx.rounded(.down))
                let y0 = Int(fy.rounded(.down))
                let tx = fx - Float(x0)
                let ty = fy - Float(y0)
                let xa = x0 < 0 ? 0 : (x0 >= width ? width - 1 : x0)
                let xb = x0 + 1 < 0 ? 0 : (x0 + 1 >= width ? width - 1 : x0 + 1)
                let ya = y0 < 0 ? 0 : (y0 >= height ? height - 1 : y0)
                let yb = y0 + 1 < 0 ? 0 : (y0 + 1 >= height ? height - 1 : y0 + 1)
                let i00 = ya * rowBytes + xa * 4 + channel
                let i10 = ya * rowBytes + xb * 4 + channel
                let i01 = yb * rowBytes + xa * 4 + channel
                let i11 = yb * rowBytes + xb * 4 + channel
                let p00 = Float(source[i00])
                let p10 = Float(source[i10])
                let p01 = Float(source[i01])
                let p11 = Float(source[i11])
                let top = p00 + (p10 - p00) * tx
                let bottom = p01 + (p11 - p01) * tx
                return (top + (bottom - top) * ty) * (1.0 / 255.0)
            }

            for y in yStart..<yEnd {
                let v = (Float(y) + 0.5) / h - 0.5
                let row = y * rowBytes
                for x in 0..<width {
                    let u = (Float(x) + 0.5) / w - 0.5
                    let cx = u * aspect
                    var r2 = (cx * cx + v * v) * radiusNorm
                    if r2 < 0 { r2 = 0 }
                    if r2 > 1 { r2 = 1 }
                    let inv = 1.0 / (1.0 + distortion * r2)
                    let bx = u * inv
                    let by = v * inv
                    let chromaScale = chroma * r2
                    let rr = bilinearChannel(0.5 + bx * (1.0 + chromaScale), 0.5 + by * (1.0 + chromaScale), 0)
                    let gg = bilinearChannel(0.5 + bx, 0.5 + by, 1)
                    let bb = bilinearChannel(0.5 + bx * (1.0 - chromaScale), 0.5 + by * (1.0 - chromaScale), 2)
                    let o = row + x * 4
                    dst[o] = CPULens.clampByte(rr)
                    dst[o + 1] = CPULens.clampByte(gg)
                    dst[o + 2] = CPULens.clampByte(bb)
                    dst[o + 3] = 255
                }
            }
        }

        // Stage 1b: box-mip downsample (2×2 average) for levels 1…n.
        for k in 1..<levelCount {
            let prevW = levelW[k - 1]
            let prevH = levelH[k - 1]
            let curW = levelW[k]
            let curH = levelH[k]
            let src = levelPtrs[k - 1]
            let dst = levelPtrs[k]
            DispatchQueue.concurrentPerform(iterations: bandCount) { band in
                let yStart = band * curH / bandCount
                let yEnd = (band + 1) * curH / bandCount
                for y in yStart..<yEnd {
                    let sy0 = min(prevH - 1, y * 2)
                    let sy1 = min(prevH - 1, y * 2 + 1)
                    for x in 0..<curW {
                        let sx0 = min(prevW - 1, x * 2)
                        let sx1 = min(prevW - 1, x * 2 + 1)
                        let i00 = (sy0 * prevW + sx0) * 4
                        let i10 = (sy0 * prevW + sx1) * 4
                        let i01 = (sy1 * prevW + sx0) * 4
                        let i11 = (sy1 * prevW + sx1) * 4
                        let o = (y * curW + x) * 4
                        dst[o] = UInt8((Int(src[i00]) + Int(src[i10]) + Int(src[i01]) + Int(src[i11]) + 2) >> 2)
                        dst[o + 1] = UInt8((Int(src[i00 + 1]) + Int(src[i10 + 1]) + Int(src[i01 + 1]) + Int(src[i11 + 1]) + 2) >> 2)
                        dst[o + 2] = UInt8((Int(src[i00 + 2]) + Int(src[i10 + 2]) + Int(src[i01 + 2]) + Int(src[i11 + 2]) + 2) >> 2)
                        dst[o + 3] = 255
                    }
                }
            }
        }

        // Stage 2: mip-based softness + highlight swirl → vignette → glare.
        let maxLod = Float(levelCount - 1)
        DispatchQueue.concurrentPerform(iterations: bandCount) { band in
            let yStart = band * height / bandCount
            let yEnd = (band + 1) * height / bandCount

            func bilinearLevel(_ k: Int, _ u: Float, _ v: Float) -> (r: Float, g: Float, b: Float) {
                let lw = levelW[k]
                let lh = levelH[k]
                let pointer = levelPtrs[k]
                let lRow = lw * 4
                let cu = u < 0 ? 0 : (u > 1 ? 1 : u)
                let cv = v < 0 ? 0 : (v > 1 ? 1 : v)
                let fx = cu * Float(lw) - 0.5
                let fy = cv * Float(lh) - 0.5
                let x0 = Int(fx.rounded(.down))
                let y0 = Int(fy.rounded(.down))
                let tx = fx - Float(x0)
                let ty = fy - Float(y0)
                let xa = x0 < 0 ? 0 : (x0 >= lw ? lw - 1 : x0)
                let xb = x0 + 1 < 0 ? 0 : (x0 + 1 >= lw ? lw - 1 : x0 + 1)
                let ya = y0 < 0 ? 0 : (y0 >= lh ? lh - 1 : y0)
                let yb = y0 + 1 < 0 ? 0 : (y0 + 1 >= lh ? lh - 1 : y0 + 1)
                let i00 = ya * lRow + xa * 4
                let i10 = ya * lRow + xb * 4
                let i01 = yb * lRow + xa * 4
                let i11 = yb * lRow + xb * 4
                func channel(_ offset: Int) -> Float {
                    let p00 = Float(pointer[i00 + offset])
                    let p10 = Float(pointer[i10 + offset])
                    let p01 = Float(pointer[i01 + offset])
                    let p11 = Float(pointer[i11 + offset])
                    let top = p00 + (p10 - p00) * tx
                    let bottom = p01 + (p11 - p01) * tx
                    return (top + (bottom - top) * ty) * (1.0 / 255.0)
                }
                return (channel(0), channel(1), channel(2))
            }

            func sampleSoft(_ u: Float, _ v: Float, _ lod: Float) -> (r: Float, g: Float, b: Float) {
                let clamped = lod < 0 ? 0 : (lod > maxLod ? maxLod : lod)
                let l0 = Int(clamped.rounded(.down))
                let l1 = l0 + 1 < levelCount ? l0 + 1 : levelCount - 1
                let t = clamped - Float(l0)
                let s0 = bilinearLevel(l0, u, v)
                if t < 0.001 || l0 == l1 { return s0 }
                let s1 = bilinearLevel(l1, u, v)
                return (s0.r + (s1.r - s0.r) * t,
                        s0.g + (s1.g - s0.g) * t,
                        s0.b + (s1.b - s0.b) * t)
            }

            for y in yStart..<yEnd {
                let v = (Float(y) + 0.5) / h - 0.5
                let row = y * rowBytes
                let cyp = v * h
                for x in 0..<width {
                    let u = (Float(x) + 0.5) / w - 0.5
                    let cxp = u * w
                    let cx = u * aspect
                    var r2 = (cx * cx + v * v) * radiusNorm
                    if r2 < 0 { r2 = 0 }
                    if r2 > 1 { r2 = 1 }

                    // Field-curvature softness: sample the mip chain at the
                    // level matching the local blur radius (smooth discs).
                    let soft = softRadius * r2
                    let lodRaw = Float(log2(Double(max(1.0, 2.0 * soft))))
                    let lod = lodRaw < 0 ? 0 : (lodRaw > maxLod ? maxLod : lodRaw)
                    let base = sampleSoft(u + 0.5, v + 0.5, lod)

                    // Swirl only reshapes highlights (speculars, gaps of
                    // light): mid/dark scene content keeps its structure.
                    let luma = 0.2126 * base.r + 0.7152 * base.g + 0.0722 * base.b
                    var weight = CPULens.smoothstep(0.52, 0.86, luma)
                    var rr = base.r
                    var gg = base.g
                    var bb = base.b
                    if swirl > 0.002 && weight > 0.002 {
                        if let swirlGuard {
                            let g = SubjectMaskEstimator.sample(swirlGuard, u: u + 0.5, v: v + 0.5)
                            let protect = g < 0 ? 0 : (g > 1 ? 1 : g)
                            weight *= 1.0 - protect
                        }
                        if weight > 0.002 {
                            // Sweep in pixels grows with r^2 like the cat's-eye
                            // vignetting; the arc is followed around the centre.
                            let rpx = (cxp * cxp + cyp * cyp).squareRoot()
                            let sweep = (swirl * r2 * minDim) / (rpx > 1 ? rpx : 1)
                            var sr: Float = 0
                            var sg: Float = 0
                            var sb: Float = 0
                            var sw: Float = 0
                            // 9 taps from the head (weight 1) to the tail
                            // (weight e^-0.6): dense enough on the mip-blurred
                            // buffer to read as one continuous streak.
                            for k in 0..<9 {
                                let s = Float(k) / 8.0
                                let a = sweep * s
                                let cs = cos(a)
                                let sn = sin(a)
                                let rx = cxp * cs - cyp * sn
                                let ry = cxp * sn + cyp * cs
                                let sample = sampleSoft(rx / w + 0.5, ry / h + 0.5, lod)
                                let wt = exp(-0.6 * s)
                                sr += sample.r * wt
                                sg += sample.g * wt
                                sb += sample.b * wt
                                sw += wt
                            }
                            // 1.9x keeps the smeared highlight reading as a
                            // bright bokeh streak instead of dimming it.
                            let arcR = min(max(sr / sw * 1.9, 0), 1)
                            let arcG = min(max(sg / sw * 1.9, 0), 1)
                            let arcB = min(max(sb / sw * 1.9, 0), 1)
                            rr = base.r + (arcR - base.r) * weight
                            gg = base.g + (arcG - base.g) * weight
                            bb = base.b + (arcB - base.b) * weight
                        }
                    }

                    // Natural optical vignetting (smoothed at the centre).
                    var t = (r2 - 0.05) / 1.20
                    if t > 0 {
                        if t > 1 { t = 1 }
                        let s = t * t * (3.0 - 2.0 * t)
                        let vig = 1.0 - vignette * s
                        rr *= vig
                        gg *= vig
                        bb *= vig
                    }

                    // Veiling glare: scatter lifts blacks and compresses
                    // contrast.
                    rr = rr * glareGain + glareLift
                    gg = gg * glareGain + glareLift
                    bb = bb * glareGain + glareLift

                    let o = row + x * 4
                    destination[o] = CPULens.clampByte(rr)
                    destination[o + 1] = CPULens.clampByte(gg)
                    destination[o + 2] = CPULens.clampByte(bb)
                    destination[o + 3] = source[o + 3]
                }
            }
        }
    }

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t0 = (x - edge0) / (edge1 - edge0)
        let t = t0 < 0 ? 0 : (t0 > 1 ? 1 : t0)
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    private static func clampByte(_ value: Float) -> UInt8 {
        let v = value * 255.0 + 0.5
        if v <= 0 { return 0 }
        if v >= 255 { return 255 }
        return UInt8(v)
    }
}
