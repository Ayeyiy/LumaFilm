import CoreGraphics
import CoreImage
import Foundation

/// Applies a film 3D LUT on the CPU, in the **sRGB-encoded display domain**.
///
/// Why this exists: the pipeline's working space is extended linear sRGB and
/// the film `.cube` tables are baked sRGB → sRGB. Every attempt to hand the
/// cube to the GPU went wrong on device (Core Image's `CIColorCube` colour
/// management in v1.0.8–v1.0.14, our own Metal 3D-texture pass in
/// v1.0.15–v1.0.17): with a film selected the frame came out crushed and red.
/// A CPU lookup has no colour management, no texture sampling, no shader, no
/// command buffer and no fallback path — the maths is the exact trilinear
/// interpolation of the `.cube` definition, i.e. the same numbers as the
/// offline Python reference.
///
/// Input / output are 8-bit sRGB-encoded bytes:
///
///   pre-LUT Core Image graph → `createCGImage(…, colorSpace: sRGB)` (Core
///   Image does the linear → sRGB encode) → trilinear lookup on those bytes,
///   mixed with the base by strength → sRGB-tagged `CGImage` → `CIImage` for
///   the post-LUT graph (Core Image decodes it back to its linear working
///   space as usual).
enum CPUColorLUT {

    /// Applies `cube` to `image` and mixes with the original by `intensity`
    /// (0 = untouched, 1 = full LUT). Returns `nil` only when the image cannot
    /// be materialised or the table is malformed — the caller then keeps the
    /// untouched image, never a "colour-managed" cube that would crush it.
    ///
    /// - Parameter context: a context whose working space is extended linear
    ///   sRGB; used to evaluate the pre-LUT graph and encode it to sRGB.
    static func apply(
        _ image: CIImage,
        cube: CubeLUT,
        intensity: Double,
        context: CIContext
    ) -> CIImage? {
        let level = Float(min(max(intensity, 0), 1))
        guard level > 0.001 else { return image }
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
        let source = UnsafeBufferPointer(start: sourcePointer, count: total)

        let n = cube.size
        let table = cube.rgb
        guard n >= 2, table.count == n * n * n * 3 else { return nil }
        let maxIndex = Float(n - 1)
        let scale = maxIndex / 255
        let keep = 1 - level
        let level255 = level * 255

        // Output is filled in place inside an NSMutableData that directly backs
        // the CGDataProvider — no extra 4-bytes-per-pixel `Data(output)` copy of
        // the whole frame on every live preview tick.
        guard let output = NSMutableData(length: total) else { return nil }
        let bandCount = min(height, max(1, ProcessInfo.processInfo.activeProcessorCount * 2))
        table.withUnsafeBufferPointer { tbl in
            guard let tablePtr = tbl.baseAddress else { return }
            let src = source
            if let srcPtr = src.baseAddress {
                let dstPtr = output.mutableBytes.assumingMemoryBound(to: UInt8.self)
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
