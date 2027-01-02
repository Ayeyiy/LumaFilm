import CoreImage
import Foundation
import Metal

/// Runs the vintage-lens optical pass on the GPU (Metal fragment shaders) for
/// stills and exports.
///
/// Two render passes per image on a private command buffer that is committed
/// and waited on before the result is handed back:
///
///   pre-lens Core Image graph → sRGB BGRA8 texture
///   → `lumaLensFragment` (distortion, lateral CA) → mid texture, then a box
///     mip chain is generated on it
///   → `lumaSwirlFragment` (mip-based field-curvature softness, highlight
///     swirl bokeh, vignetting, veiling glare) → output texture
///   → sRGB BGRA8 texture wrapped back as a `CIImage`
///
/// The live viewfinder never calls this: the preview runs the same optics on
/// the CPU inside `CPUColorLUT`'s byte pass (see `CPULens`). Mixing custom
/// Metal passes with an open Core Image command buffer made the v1.0.49/v1.0.50
/// viewfinder blank on device, so the preview path no longer contains any
/// custom Metal at all.
///
/// Before the first real use the GPU pass is compared against the `CPULens`
/// reference on a small test chart. If the two disagree (or the Metal pass is
/// unavailable) the verdict is cached as failed, `apply` returns `nil` and the
/// pipeline falls back to the CPU lens pass — never a blank or broken still.
final class LensRenderer {
    static let shared = LensRenderer()

    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private let pipeline: MTLRenderPipelineState?
    private let swirlPipeline: MTLRenderPipelineState?
    private let sRGB: CGColorSpace
    private let context: CIContext

    private let lock = NSRecursiveLock()
    private var frameTextures: [String: (source: MTLTexture, mid: MTLTexture, output: MTLTexture)] = [:]
    /// Cached self-check verdict: nil = not checked yet.
    private var verified: Bool?
    private var failureReason = ""
    /// 1×1 zero mask bound whenever a frame has no subject protection map.
    private var zeroMask: MTLTexture?

    private(set) var isAvailable: Bool = false
    private(set) var unavailableReason: String = ""

    init() {
        let dev = MTLCreateSystemDefaultDevice()
        device = dev
        queue = dev?.makeCommandQueue()
        sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        context = RenderService.makeContext(device: dev, output: sRGB)

        guard let dev else {
            pipeline = nil
            swirlPipeline = nil
            unavailableReason = "no Metal device"
            return
        }
        guard let library = dev.makeDefaultLibrary() else {
            pipeline = nil
            swirlPipeline = nil
            unavailableReason = "default.metallib missing"
            return
        }
        guard let vertex = library.makeFunction(name: "lumaLUTVertex"),
              let optics = library.makeFunction(name: "lumaLensFragment"),
              let swirl = library.makeFunction(name: "lumaSwirlFragment") else {
            pipeline = nil
            swirlPipeline = nil
            unavailableReason = "lens shader functions missing"
            return
        }
        func makePipeline(_ fragment: MTLFunction) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try? dev.makeRenderPipelineState(descriptor: descriptor)
        }
        let opticsState = makePipeline(optics)
        let swirlState = makePipeline(swirl)
        if opticsState != nil, swirlState != nil {
            pipeline = opticsState
            swirlPipeline = swirlState
            isAvailable = true
        } else {
            pipeline = nil
            swirlPipeline = nil
            unavailableReason = "pipeline creation failed"
        }
    }

    /// One-line diagnostic for Settings (never triggers the self-check).
    var statusText: String {
        lock.lock()
        defer { lock.unlock() }
        if !isAvailable { return "不可用（\(unavailableReason)）" }
        switch verified {
        case .none: return "GPU 待自检"
        case .some(true): return "GPU（自检通过）"
        case .some(false): return "CPU 回退（\(failureReason)）"
        }
    }

    /// Returns the optically-modified image, or `nil` when the GPU pass cannot
    /// run or did not pass its self-check (the caller then runs the CPU lens
    /// pass in `CPUColorLUT` — never a broken frame).
    func apply(_ image: CIImage, profile: LensProfile, subjectMask: SubjectMask? = nil) -> CIImage? {
        guard profile.isActive else { return image }
        lock.lock()
        defer { lock.unlock() }
        guard isUsableLocked(profile: profile) else { return nil }
        return applyLocked(image, profile: profile, subjectMask: subjectMask)
    }

    /// Runs the self-check once, on the first still that needs a lens pass.
    private func isUsableLocked(profile: LensProfile) -> Bool {
        if let cached = verified { return cached }
        guard isAvailable else {
            verified = false
            failureReason = unavailableReason
            return false
        }
        let ok = verifyLocked(profile: profile)
        verified = ok
        if !ok { failureReason = "输出与 CPU 参考不一致" }
        return ok
    }

    /// Renders a smooth 48×48 test chart through the GPU pass and through the
    /// `CPULens` reference and compares the RGB bytes. Any broken link in the
    /// chain (texture not written, alpha lost, wrong orientation, wrong domain)
    /// turns up as a large difference and disables the GPU pass for good.
    private func verifyLocked(profile: LensProfile) -> Bool {
        let dim = 48
        var sourceBytes = [UInt8](repeating: 255, count: dim * dim * 4)
        for y in 0..<dim {
            for x in 0..<dim {
                let fx = Float(x) / Float(dim - 1)
                let fy = Float(y) / Float(dim - 1)
                // Smooth gradients + two soft colour blobs: exercises the
                // warp, CA, softness, vignetting and glare terms without
                // sharp edges (CPULens blurs with 4 taps, the shader 12).
                let dxA = fx - 0.35, dyA = fy - 0.40
                let dxB = fx - 0.72, dyB = fy - 0.68
                let blobA = max(0, 1 - 2.2 * (dxA * dxA + dyA * dyA).squareRoot())
                let blobB = max(0, 1 - 2.4 * (dxB * dxB + dyB * dyB).squareRoot())
                let r = 40 + 150 * fx + 40 * blobA
                let g = 50 + 120 * fy + 50 * blobB
                let b = 60 + 130 * (1 - (fx + fy) * 0.5) + 30 * blobA
                let i = (y * dim + x) * 4
                sourceBytes[i] = UInt8(min(max(r, 0), 255))
                sourceBytes[i + 1] = UInt8(min(max(g, 0), 255))
                sourceBytes[i + 2] = UInt8(min(max(b, 0), 255))
                sourceBytes[i + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(sourceBytes) as CFData),
              let cg = CGImage(
                width: dim,
                height: dim,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: dim * 4,
                space: sRGB,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else { return false }

        let ctx = RenderService.shared.srgbContext
        let bounds = CGRect(x: 0, y: 0, width: dim, height: dim)
        let input = CIImage(cgImage: cg)

        // CPU reference on the exact sRGB bytes the GPU pass receives.
        var cpuInput = [UInt8](repeating: 0, count: dim * dim * 4)
        cpuInput.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            ctx.render(input, toBitmap: base, rowBytes: dim * 4, bounds: bounds, format: .RGBA8, colorSpace: sRGB)
        }
        var cpuOut = [UInt8](repeating: 0, count: dim * dim * 4)
        cpuInput.withUnsafeBufferPointer { src in
            cpuOut.withUnsafeMutableBufferPointer { dst in
                guard let srcBase = src.baseAddress, let dstBase = dst.baseAddress else { return }
                CPULens.apply(source: srcBase, destination: dstBase, width: dim, height: dim, profile: profile)
            }
        }

        // GPU pass on its own command buffer, committed and waited on, then
        // read back through Core Image like a real still.
        guard let gpuImage = applyLocked(input, profile: profile, subjectMask: nil) else { return false }
        var gpuOut = [UInt8](repeating: 0, count: dim * dim * 4)
        gpuOut.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            ctx.render(gpuImage, toBitmap: base, rowBytes: dim * 4, bounds: bounds, format: .RGBA8, colorSpace: sRGB)
        }

        var sum = 0
        var peak = 0
        for i in stride(from: 0, to: dim * dim * 4, by: 4) {
            for c in 0..<3 {
                let d = abs(Int(cpuOut[i + c]) - Int(gpuOut[i + c]))
                sum += d
                if d > peak { peak = d }
            }
        }
        let mean = Double(sum) / Double(dim * dim * 3)
        return mean <= 6.0 && peak <= 48
    }

    /// Private-buffer render of the two-pass lens chain. Callers hold `lock`.
    private func applyLocked(_ image: CIImage, profile: LensProfile, subjectMask: SubjectMask?) -> CIImage? {
        guard let device = device, let pipeline = pipeline, let swirlPipeline = swirlPipeline,
              let queue = queue else { return nil }
        let extent = image.extent.integral
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        let width = Int(extent.width)
        let height = Int(extent.height)

        let normalized = image.transformed(by: CGAffineTransform(
            translationX: -extent.origin.x,
            y: -extent.origin.y
        ))
        let softRadius = Float(profile.edgeSoftness) * Float(min(width, height))
        let maxByDim = Int(log2(Double(max(2, min(width, height))))) + 1
        let levels = max(2, min(CPULens.mipLevelCount(softRadius: softRadius), maxByDim))
        guard let textures = frameTextures(for: width, height: height, levels: levels, device: device),
              let buffer = queue.makeCommandBuffer() else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        context.render(
            normalized,
            to: textures.source,
            commandBuffer: buffer,
            bounds: bounds,
            colorSpace: sRGB
        )

        var p0 = SIMD4<Float>(
            Float(profile.distortion),
            Float(profile.chromaticAberration),
            Float(profile.edgeSoftness),
            Float(profile.vignette)
        )
        var p1 = SIMD4<Float>(
            Float(profile.veilingGlare),
            1.0 / Float(width),
            1.0 / Float(height),
            Float(width) / Float(height)
        )
        // Subject protection: the mask is an r8Unorm grid sampled with the
        // pass-2 uv; 1 = keep sharp (no swirl), 0 = background.
        var maskTexture: MTLTexture?
        if let subjectMask {
            maskTexture = makeMaskTexture(for: subjectMask, device: device)
        }
        let boundMask = maskTexture ?? zeroMaskTexture(device: device)
        var p2 = SIMD4<Float>(Float(profile.swirl), maskTexture != nil ? 1 : 0, 0, 0)
        var p3 = SIMD4<Float>(Float(max(0, textures.mid.mipmapLevelCount - 1)), 0, 0, 0)

        func encodePass(
            _ state: MTLRenderPipelineState,
            from input: MTLTexture,
            to output: MTLTexture,
            params: Int,
            mask: MTLTexture?
        ) {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = output
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.setRenderPipelineState(state)
            encoder.setViewport(MTLViewport(
                originX: 0, originY: 0,
                width: Double(width), height: Double(height),
                znear: 0, zfar: 1
            ))
            encoder.setFragmentTexture(input, index: 0)
            if let mask {
                encoder.setFragmentTexture(mask, index: 1)
            }
            withUnsafeBytes(of: &p0) { raw in
                encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
            }
            withUnsafeBytes(of: &p1) { raw in
                encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 1)
            }
            if params >= 3 {
                withUnsafeBytes(of: &p2) { raw in
                    encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 2)
                }
            }
            if params >= 4 {
                withUnsafeBytes(of: &p3) { raw in
                    encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 3)
                }
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }

        // Pass 1: distortion / CA → mid (mip level 0).
        encodePass(pipeline, from: textures.source, to: textures.mid, params: 2, mask: nil)
        // Build the box mip chain on mid: pass 2 samples it at the LOD that
        // matches the local field-curvature blur radius (smooth discs instead
        // of sparse tap ghosts).
        if textures.mid.mipmapLevelCount > 1, let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: textures.mid)
            blit.endEncoding()
        }
        // Pass 2: mip softness + highlight swirl bokeh + vignetting + glare.
        encodePass(swirlPipeline, from: textures.mid, to: textures.output, params: 4, mask: boundMask)

        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { return nil }
        return CIImage(mtlTexture: textures.output, options: [.colorSpace: sRGB])
    }

    /// Builds an r8Unorm texture from a subject mask grid (tiny: ~48×48).
    private func makeMaskTexture(for mask: SubjectMask, device: MTLDevice) -> MTLTexture? {
        let gw = mask.width
        let gh = mask.height
        guard gw > 0, gh > 0, mask.values.count == gw * gh else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: gw,
            height: gh,
            mipmapped: false
        )
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        var bytes = [UInt8](repeating: 0, count: gw * gh)
        for i in 0..<bytes.count {
            let v = mask.values[i]
            bytes[i] = UInt8(min(max(v, 0), 1) * 255 + 0.5)
        }
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            texture.replace(
                region: MTLRegionMake2D(0, 0, gw, gh),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: gw
            )
        }
        return texture
    }

    /// 1×1 zero mask used when no subject protection map is active.
    private func zeroMaskTexture(device: MTLDevice) -> MTLTexture? {
        if let cached = zeroMask { return cached }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: 1,
            height: 1,
            mipmapped: false
        )
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        var zero: UInt8 = 0
        withUnsafeBytes(of: &zero) { raw in
            guard let base = raw.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: base, bytesPerRow: 1)
        }
        zeroMask = texture
        return texture
    }

    private func frameTextures(
        for width: Int,
        height: Int,
        levels: Int,
        device: MTLDevice
    ) -> (source: MTLTexture, mid: MTLTexture, output: MTLTexture)? {
        let key = "\(width)x\(height)x\(levels)"
        if let cached = frameTextures[key] { return cached }
        func make(mipLevels: Int = 1) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: width,
                height: height,
                mipmapped: mipLevels > 1
            )
            descriptor.mipmapLevelCount = mipLevels
            descriptor.usage = [.shaderRead, .renderTarget]
            descriptor.storageMode = .shared
            return device.makeTexture(descriptor: descriptor)
        }
        guard let source = make(), let mid = make(mipLevels: levels), let output = make() else { return nil }
        if frameTextures.count >= 3 { frameTextures.removeAll() }
        frameTextures[key] = (source, mid, output)
        return (source, mid, output)
    }
}
