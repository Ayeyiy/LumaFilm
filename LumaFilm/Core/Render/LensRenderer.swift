import CoreImage
import Foundation
import Metal

/// Runs the vintage-lens optical pass on the GPU (Metal fragment shader).
///
/// One render pass per processed frame, sharing the caller's `MTLCommandBuffer`
/// when there is one (live viewfinder), so the whole chain
///   pre-lens Core Image graph → sRGB BGRA8 texture
///   → `lumaLensFragment` (distortion, lateral CA, edge softness, vignette,
///     veiling glare)
///   → sRGB BGRA8 texture wrapped back as a `CIImage`
/// stays on the GPU with no CPU readback. Exports use a private command buffer.
///
/// The pass works on sRGB-encoded values (same domain as the LUT pass): the
/// optical terms are evaluated directly on those encoded pixels, which keeps
/// results predictable and matches how the preview has always been rendered.
final class LensRenderer {
    static let shared = LensRenderer()

    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private let pipeline: MTLRenderPipelineState?
    private let sRGB: CGColorSpace
    private let context: CIContext

    private let lock = NSRecursiveLock()
    private var frameTextures: [String: (source: MTLTexture, output: MTLTexture)] = [:]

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
            unavailableReason = "no Metal device"
            return
        }
        guard let library = dev.makeDefaultLibrary() else {
            pipeline = nil
            unavailableReason = "default.metallib missing"
            return
        }
        guard let vertex = library.makeFunction(name: "lumaLUTVertex"),
              let fragment = library.makeFunction(name: "lumaLensFragment") else {
            pipeline = nil
            unavailableReason = "lens shader functions missing"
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

    /// Returns the optically-modified image, or nil when the pass cannot run
    /// (the caller then keeps the unmodified image — never a broken frame).
    func apply(
        _ image: CIImage,
        profile: LensProfile,
        commandBuffer: MTLCommandBuffer?
    ) -> CIImage? {
        guard profile.isActive else { return image }
        lock.lock()
        defer { lock.unlock() }
        guard let device, let pipeline, let queue else { return nil }
        let extent = image.extent.integral
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        let width = Int(extent.width)
        let height = Int(extent.height)

        let normalized = image.transformed(by: CGAffineTransform(
            translationX: -extent.origin.x,
            y: -extent.origin.y
        ))
        guard let textures = frameTextures(for: width, height: height, device: device) else { return nil }

        let ownedBuffer = commandBuffer == nil
        guard let buffer = commandBuffer ?? queue.makeCommandBuffer() else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        context.render(
            normalized,
            to: textures.source,
            commandBuffer: buffer,
            bounds: bounds,
            colorSpace: sRGB
        )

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
        withUnsafeBytes(of: &p0) { raw in
            encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
        }
        withUnsafeBytes(of: &p1) { raw in
            encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 1)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        if ownedBuffer {
            buffer.commit()
            buffer.waitUntilCompleted()
        }
        return CIImage(mtlTexture: textures.output, options: [.colorSpace: sRGB])
    }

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
}
