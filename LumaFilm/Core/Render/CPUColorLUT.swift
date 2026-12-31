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
        guard let rendered = context.createCGImage(normalized, from: rect, format: .RGBA8, colorSpace: sRGB) else {
            return nil
        }

        // Re-draw into a bitmap with an explicit RGBA byte order so the byte
        // layout below is guaranteed (not inferred from CIFormat).
        let bytesPerRow = width * 4
        let total = bytesPerRow * height
        var source = [UInt8](repeating: 0, count: total)
        let drawn: Bool = source.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: sRGB,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else { return false }
            ctx.draw(rendered, in: rect)
            return true
        }
        guard drawn else { return nil }

        let n = cube.size
        let table = cube.rgb
        guard n >= 2, table.count == n * n * n * 3 else { return nil }
        let maxIndex = Float(n - 1)
        let scale = maxIndex / 255
        let keep = 1 - level

        var output = [UInt8](repeating: 0, count: total)
        let bandCount = min(height, max(1, ProcessInfo.processInfo.activeProcessorCount * 2))
        table.withUnsafeBufferPointer { tbl in
            source.withUnsafeBufferPointer { src in
                output.withUnsafeMutableBufferPointer { dst in
                    guard let tablePtr = tbl.baseAddress,
                          let srcPtr = src.baseAddress,
                          let dstPtr = dst.baseAddress else { return }
                    DispatchQueue.concurrentPerform(iterations: bandCount) { band in
                        let yStart = band * height / bandCount
                        let yEnd = (band + 1) * height / bandCount
                        var i = yStart * bytesPerRow
                        let end = yEnd * bytesPerRow
                        while i < end {
                            let r = Float(srcPtr[i]) * scale
                            let g = Float(srcPtr[i + 1]) * scale
                            let b = Float(srcPtr[i + 2]) * scale
                            let graded = lookup(tablePtr, n: n, maxIndex: maxIndex,
                                                r: min(max(r, 0), maxIndex),
                                                g: min(max(g, 0), maxIndex),
                                                b: min(max(b, 0), maxIndex))
                            // `graded` is 0...1; the source bytes are 0...255.
                            // Forgetting the *255 here made the 100 % result
                            // land in 0...1 and quantise to black.
                            let rr = Float(srcPtr[i]) * keep + graded.0 * level * 255 + 0.5
                            let gg = Float(srcPtr[i + 1]) * keep + graded.1 * level * 255 + 0.5
                            let bb = Float(srcPtr[i + 2]) * keep + graded.2 * level * 255 + 0.5
                            dstPtr[i] = UInt8(min(max(rr, 0), 255))
                            dstPtr[i + 1] = UInt8(min(max(gg, 0), 255))
                            dstPtr[i + 2] = UInt8(min(max(bb, 0), 255))
                            dstPtr[i + 3] = srcPtr[i + 3]
                            i += 4
                        }
                    }
                }
            }
        }

        let data = Data(output)
        guard let provider = CGDataProvider(data: data as CFData),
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

    /// Trilinear interpolation on a unit-cube RGB table laid out with red
    /// varying fastest — identical to `CubeLUT.sampleTable` and the reference
    /// implementation. Inputs are already scaled to `0…(n-1)`.
    private static func lookup(
        _ table: UnsafePointer<Float>,
        n: Int,
        maxIndex: Float,
        r: Float,
        g: Float,
        b: Float
    ) -> (Float, Float, Float) {
        let x0 = min(Int(r), n - 1), x1 = min(x0 + 1, n - 1)
        let y0 = min(Int(g), n - 1), y1 = min(y0 + 1, n - 1)
        let z0 = min(Int(b), n - 1), z1 = min(z0 + 1, n - 1)
        let fx = r - Float(x0), fy = g - Float(y0), fz = b - Float(z0)

        let row00 = (z0 * n + y0) * n * 3
        let row10 = (z0 * n + y1) * n * 3
        let row01 = (z1 * n + y0) * n * 3
        let row11 = (z1 * n + y1) * n * 3
        let o0 = x0 * 3, o1 = x1 * 3

        let c000 = row00 + o0, c100 = row00 + o1
        let c010 = row10 + o0, c110 = row10 + o1
        let c001 = row01 + o0, c101 = row01 + o1
        let c011 = row11 + o0, c111 = row11 + o1

        // One channel of the trilinear interpolation.
        func channel(_ offset: Int) -> Float {
            let v000 = table[c000 + offset], v100 = table[c100 + offset]
            let v010 = table[c010 + offset], v110 = table[c110 + offset]
            let v001 = table[c001 + offset], v101 = table[c101 + offset]
            let v011 = table[c011 + offset], v111 = table[c111 + offset]
            let c00 = v000 + (v100 - v000) * fx
            let c10 = v010 + (v110 - v010) * fx
            let c01 = v001 + (v101 - v001) * fx
            let c11 = v011 + (v111 - v011) * fx
            let c0 = c00 + (c10 - c00) * fy
            let c1 = c01 + (c11 - c01) * fy
            return c0 + (c1 - c0) * fz
        }
        return (channel(0), channel(1), channel(2))
    }
}
