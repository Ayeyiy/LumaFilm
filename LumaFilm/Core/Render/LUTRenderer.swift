import CoreImage
import Foundation
import Metal

/// Applies a film 3D LUT with a Metal pass whose maths we control completely.
///
/// The `.cube` tables are baked sRGB-encoded → sRGB-encoded. Core Image's own
/// `CIColorCube` kept receiving linear-light values (crushed shadows, red
/// push), so the LUT step is taken out of Core Image:
///
///   pre-LUT Core Image graph → BGRA8 texture (sRGB-encoded bytes, known)
///   → fragment shader sampling a 3D LUT texture with hardware trilinear
///     filtering at exactly those sRGB-encoded coordinates, mixed with the
///     base by strength
///   → BGRA8 texture tagged sRGB, handed back as a `CIImage` for the
///     post-LUT graph.
///
/// Used for the live viewfinder only (a Metal command buffer is already being
/// encoded, so no CPU round trip is needed); stills keep the `CPUColorLUT`
/// reference path. Before a cube is accepted the GPU output is checked against
/// the CPU lookup on a small test image — if the two disagree the cube is
/// marked failed and every frame silently falls back to the CPU path.
final class LUTRenderer {
    static let shared = LUTRenderer()
    /// UserDefaults switch (Settings → 色彩空间): force the CPU path when off.
    static let userDefaultsKey = "render.gpuPreviewLUT"

    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private let pipeline: MTLRenderPipelineState?
    private let sRGB: CGColorSpace
    /// Context used only to evaluate the pre-LUT graph before the lookup. It
    /// renders with an explicit sRGB output colour space, so the texture holds
    /// the sRGB-encoded display values the cube was baked for.
    private let context: CIContext

    private let lock = NSRecursiveLock()
    private var lutTextures: [String: MTLTexture] = [:]
    /// Reused full-frame work textures (source / output) keyed by size, so a
    /// 60 Hz preview does not allocate two textures per frame.
    private var frameTextures: [String: (source: MTLTexture, output: MTLTexture)] = [:]
    /// Per-cube self-check verdicts (cube id → GPU matches CPU reference).
    private var verified: [String: Bool] = [:]
    private var lastFailureReason: String?

    /// Whether the Metal pass is available at all.
    private(set) var isAvailable: Bool = false
    /// Why the Metal pass is unavailable, if it is.
    private(set) var unavailableReason: String = ""

    init() {
        let dev = MTLCreateSystemDefaultDevice()
        device = dev
        queue = dev?.makeCommandQueue()
        sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        context = RenderService.makeContext(device: dev, output: sRGB)

        guard let dev else {
            pipeline = nil
            unavailableReason = "no Metal device"
            return
        }
        guard let library = dev.makeDefaultLibrary() else {
            pipeline = nil
            unavailableReason = "default.metallib missing"
            return
        }
        guard let vertex = library.makeFunction(name: "lumaLUTVertex"),
              let fragment = library.makeFunction(name: "lumaLUTFragment") else {
            pipeline = nil
            unavailableReason = "shader functions missing"
            return
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        do {
            pipeline = try dev.makeRenderPipelineState(descriptor: descriptor)
            isAvailable = true
        } catch {
            pipeline = nil
            unavailableReason = "pipeline: \(error.localizedDescription)"
        }
    }

    /// The user-facing switch (default on). Read live from UserDefaults.
    var isUserEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.userDefaultsKey) as? Bool ?? true
    }

    /// One-line diagnostic for Settings.
    var statusText: String {
        if !isAvailable { return "不可用（\(unavailableReason)）" }
        if !isUserEnabled { return "已关闭，使用 CPU" }
        if let reason = lastFailureReason { return "自检未通过，已回退 CPU（\(reason)）" }
        if !verified.isEmpty { return "已启用并通过自检" }
        return "已启用（首次使用时自检）"
    }

    /// Whether the GPU pass may be used for `cube` right now. The first call
    /// per cube runs a small CPU-vs-GPU comparison and caches the verdict.
    func canApply(cube: CubeLUT) -> Bool {
        guard isAvailable, isUserEnabled else { return false }
        lock.lock()
        defer { lock.unlock() }
        if let known = verified[cube.id] { return known }
        let ok = verify(cube)
        verified[cube.id] = ok
        if !ok { lastFailureReason = "输出与 CPU 参考不一致" }
        return ok
    }

    /// Returns the LUT applied to `image`, or `nil` if the Metal pass could not
    /// be performed (the caller then falls back to `CPUColorLUT`).
    ///
    /// - Parameters:
    ///   - intensity: 0…1 blend between the original and the graded image.
    ///   - commandBuffer: command buffer from the caller's queue. When supplied
    ///     the pre-LUT render, the lookup and the caller's later render share
    ///     one command buffer (ordered, no CPU wait); otherwise a private
    ///     command buffer is committed and waited on.
    func apply(
        _ image: CIImage,
        cube: CubeLUT,
        intensity: Double,
        commandBuffer: MTLCommandBuffer?
    ) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        return applyLocked(image, cube: cube, intensity: intensity, commandBuffer: commandBuffer)
    }

    private func applyLocked(
        _ image: CIImage,
        cube: CubeLUT,
        intensity: Double,
        commandBuffer: MTLCommandBuffer?
    ) -> CIImage? {
        guard let device, let pipeline, let queue else { return nil }
        let extent = image.extent.integral
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        let width = Int(extent.width)
        let height = Int(extent.height)

        let normalized = image.transformed(by: CGAffineTransform(
            translationX: -extent.origin.x,
            y: -extent.origin.y
        ))

        guard let textures = frameTextures(for: width, height: height, device: device),
              let lutTexture = lutTexture(for: cube, device: device) else {
            return nil
        }

        let ownedBuffer = commandBuffer == nil
        guard let buffer = commandBuffer ?? queue.makeCommandBuffer() else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        // 1. Evaluate the pre-LUT graph into an sRGB-encoded BGRA8 texture.
        context.render(
            normalized,
            to: textures.source,
            commandBuffer: buffer,
            bounds: bounds,
            colorSpace: sRGB
        )

        // 2. Our own lookup + strength mix.
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = textures.output
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setViewport(MTLViewport(
            originX: 0, originY: 0,
            width: Double(width), height: Double(height),
            znear: 0, zfar: 1
        ))
        encoder.setFragmentTexture(textures.source, index: 0)
        encoder.setFragmentTexture(lutTexture, index: 1)
        var params = SIMD4<Float>(
            Float(min(max(intensity, 0), 1)),
            Float(cube.size),
            0,
            0
        )
        withUnsafeBytes(of: &params) { raw in
            encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        if ownedBuffer {
            buffer.commit()
            buffer.waitUntilCompleted()
        }
        return CIImage(mtlTexture: textures.output, options: [.colorSpace: sRGB])
    }

    // MARK: - Frame textures

    private func frameTextures(
        for width: Int,
        height: Int,
        device: MTLDevice
    ) -> (source: MTLTexture, output: MTLTexture)? {
        let key = "\(width)x\(height)"
        if let cached = frameTextures[key] { return cached }

        func make() -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: width,
                height: height,
                mipmapped: false
            )
            descriptor.usage = [.shaderRead, .renderTarget]
            descriptor.storageMode = .shared
            return device.makeTexture(descriptor: descriptor)
        }
        guard let source = make(), let output = make() else { return nil }
        if frameTextures.count >= 3 { frameTextures.removeAll() }
        frameTextures[key] = (source, output)
        return (source, output)
    }

    // MARK: - Self-check

    /// Runs the GPU pass and `CPUColorLUT` on the same 16×16 sRGB test grid and
    /// compares the results. Any domain / channel-order / colour-space mistake
    /// shows up as a large difference and disables the GPU path for this cube.
    private func verify(_ cube: CubeLUT) -> Bool {
        let dim = 16
        var sourceBytes = [UInt8](repeating: 255, count: dim * dim * 4)
        for i in 0..<(dim * dim) {
            let r = (i % dim) * 17
            let g = ((i / dim) % dim) * 17
            let b = ((i * 7 + (i / dim) * 3) % dim) * 17
            sourceBytes[i * 4] = UInt8(r)
            sourceBytes[i * 4 + 1] = UInt8(g)
            sourceBytes[i * 4 + 2] = UInt8(b)
            sourceBytes[i * 4 + 3] = 255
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

        let input = CIImage(cgImage: cg)
        let ctx = RenderService.shared.srgbContext
        guard let cpu = CPUColorLUT.apply(input, cube: cube, intensity: 1, context: ctx),
              let gpu = applyLocked(input, cube: cube, intensity: 1, commandBuffer: nil) else {
            return false
        }

        func bytes(_ image: CIImage) -> [UInt8]? {
            let rect = image.extent.integral
            guard Int(rect.width) == dim, Int(rect.height) == dim else { return nil }
            var out = [UInt8](repeating: 0, count: dim * dim * 4)
            out.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return }
                ctx.render(
                    image,
                    toBitmap: base,
                    rowBytes: dim * 4,
                    bounds: CGRect(x: 0, y: 0, width: dim, height: dim),
                    format: .RGBA8,
                    colorSpace: sRGB
                )
            }
            return out
        }
        guard let a = bytes(cpu), let b = bytes(gpu) else { return false }
        var sum = 0
        var peak = 0
        for i in stride(from: 0, to: a.count, by: 4) {
            for c in 0..<3 {
                let d = abs(Int(a[i + c]) - Int(b[i + c]))
                sum += d
                if d > peak { peak = d }
            }
        }
        let mean = Double(sum) / Double(dim * dim * 3)
        return mean <= 3.0 && peak <= 18
    }

    // MARK: - 3D LUT textures

    /// Builds (and caches) a 3D Metal texture from the cube table: x = red,
    /// y = green, z = blue, red varying fastest — the same layout the `.cube`
    /// definition and `CubeLUT.sample` use.
    private func lutTexture(for cube: CubeLUT, device: MTLDevice) -> MTLTexture? {
        if let cached = lutTextures[cube.id] { return cached }

        let n = cube.size
        // `rgba16Float` (not `rgba32Float`): 32-bit float textures are not
        // linearly filterable on many iOS GPUs, and a non-filterable format
        // silently returns wrong samples from the hardware trilinear lookup.
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba16Float
        descriptor.width = n
        descriptor.height = n
        descriptor.depth = n
        descriptor.mipmapLevelCount = 1
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }

        let count = n * n * n
        var rgba = [UInt16](repeating: 0, count: count * 4)
        cube.rgb.withUnsafeBufferPointer { rgb in
            for i in 0..<count {
                let src = i * 3
                let dst = i * 4
                rgba[dst] = Float16(rgb[src]).bitPattern
                rgba[dst + 1] = Float16(rgb[src + 1]).bitPattern
                rgba[dst + 2] = Float16(rgb[src + 2]).bitPattern
                rgba[dst + 3] = Float16(1).bitPattern
            }
        }
        rgba.withUnsafeBytes { raw in
            texture.replace(
                region: MTLRegionMake3D(0, 0, 0, n, n, n),
                mipmapLevel: 0,
                slice: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: n * MemoryLayout<UInt16>.size * 4,
                bytesPerImage: n * n * MemoryLayout<UInt16>.size * 4
            )
        }

        lutTextures[cube.id] = texture
        if lutTextures.count > 12 {
            lutTextures.removeAll()
            lutTextures[cube.id] = texture
        }
        return texture
    }
}
