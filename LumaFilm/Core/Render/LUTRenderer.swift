import CoreImage
import Foundation
import Metal

/// Applies a film 3D LUT with a Metal render pass whose maths we control
/// completely.
///
/// The `.cube` tables are baked sRGB-encoded → sRGB-encoded. Every earlier
/// release (v1.0.8–v1.0.14) tried to get Core Image's `CIColorCube` to
/// evaluate them on sRGB-encoded values — via `CIColorCubeWithColorSpace`,
/// built-in tone-curve filters, custom `CIColorKernel`s, a gamma-encoded
/// working space, and finally a runtime probe that re-baked the table for the
/// detected domain. On device the cube kept receiving linear-light values
/// (crushed shadows, red push on warm light) and the probe / adaptation path
/// never produced a stable result.
///
/// So Core Image is taken out of the LUT step entirely:
///
///   pre-LUT Core Image graph → BGRA8 texture (sRGB-encoded bytes, known)
///   → fragment shader sampling a 3D LUT texture with hardware trilinear
///     filtering at exactly those sRGB-encoded coordinates, mixed with the
///     base by strength
///   → BGRA8 texture tagged sRGB, handed back as a `CIImage` for the
///     post-LUT graph.
///
/// The shader does the same trilinear lookup the offline Python reference and
/// the `.cube` definition use, so the device result equals the reference
/// render pixel for pixel — there is nothing left to detect or compensate.
final class LUTRenderer {
    static let shared = LUTRenderer()

    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private let pipeline: MTLRenderPipelineState?
    private let sRGB: CGColorSpace
    /// Context used only to evaluate the pre-LUT graph before the lookup. It
    /// renders with an explicit sRGB output colour space, so the texture holds
    /// the sRGB-encoded display values the cube was baked for.
    private let context: CIContext

    private let lock = NSLock()
    private var lutTextures: [String: MTLTexture] = [:]

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct LUTVertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex LUTVertexOut lumaLUTVertex(uint vid [[vertex_id]]) {
        float2 p = float2(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0);
        LUTVertexOut out;
        out.position = float4(p, 0.0, 1.0);
        out.uv = float2((p.x + 1.0) * 0.5, (1.0 - p.y) * 0.5);
        return out;
    }

    fragment float4 lumaLUTFragment(LUTVertexOut in [[stage_in]],
                                    texture2d<float> source [[texture(0)]],
                                    texture3d<float> cube [[texture(1)]],
                                    constant float4 &params [[buffer(0)]]) {
        constexpr sampler srcSampler(filter::nearest, address::clamp_to_edge);
        constexpr sampler cubeSampler(filter::linear, address::clamp_to_edge);
        float4 base = source.sample(srcSampler, in.uv);
        float3 rgb = clamp(base.rgb, 0.0, 1.0);
        float n = params.y;
        // Map the [0, 1] value range onto the texel centres of the 3D table so
        // hardware trilinear filtering reproduces the .cube definition exactly.
        float3 coord = (rgb * (n - 1.0) + 0.5) / n;
        float3 graded = cube.sample(cubeSampler, coord).rgb;
        return float4(mix(base.rgb, graded, params.x), base.a);
    }
    """

    init() {
        let dev = MTLCreateSystemDefaultDevice()
        device = dev
        queue = dev?.makeCommandQueue()
        sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        context = RenderService.makeContext(device: dev, output: sRGB)

        if let dev,
           let library = try? dev.makeLibrary(source: LUTRenderer.shaderSource, options: nil),
           let vertex = library.makeFunction(name: "lumaLUTVertex"),
           let fragment = library.makeFunction(name: "lumaLUTFragment") {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? dev.makeRenderPipelineState(descriptor: descriptor)
        } else {
            pipeline = nil
        }
    }

    /// Returns the LUT applied to `image`, or `nil` if the Metal pass could not
    /// be performed (the caller then falls back to Core Image's `CIColorCube`).
    ///
    /// - Parameters:
    ///   - intensity: 0…1 blend between the original and the graded image.
    ///   - commandBuffer: optional command buffer from the caller's queue. When
    ///     supplied the pre-LUT render, the lookup and the caller's later render
    ///     share one command buffer (ordered, no CPU wait); otherwise a private
    ///     command buffer is committed and waited on.
    func apply(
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

        func makeTexture() -> MTLTexture? {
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
        guard let sourceTexture = makeTexture(),
              let outputTexture = makeTexture(),
              let lutTexture = lutTexture(for: cube, device: device) else {
            return nil
        }

        let ownedBuffer = commandBuffer == nil
        guard let buffer = commandBuffer ?? queue.makeCommandBuffer() else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        // 1. Evaluate the pre-LUT graph into an sRGB-encoded BGRA8 texture.
        context.render(
            normalized,
            to: sourceTexture,
            commandBuffer: buffer,
            bounds: bounds,
            colorSpace: sRGB
        )

        // 2. Our own lookup + strength mix.
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = outputTexture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setViewport(MTLViewport(
            originX: 0, originY: 0,
            width: Double(width), height: Double(height),
            znear: 0, zfar: 1
        ))
        encoder.setFragmentTexture(sourceTexture, index: 0)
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
        return CIImage(mtlTexture: outputTexture, options: [.colorSpace: sRGB])
    }

    // MARK: - 3D LUT textures

    /// Builds (and caches) a 3D Metal texture from the cube table: x = red,
    /// y = green, z = blue, red varying fastest — the same layout the `.cube`
    /// definition and `CubeLUT.sample` use.
    private func lutTexture(for cube: CubeLUT, device: MTLDevice) -> MTLTexture? {
        lock.lock()
        if let cached = lutTextures[cube.id] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let n = cube.size
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba32Float
        descriptor.width = n
        descriptor.height = n
        descriptor.depth = n
        descriptor.mipmapLevelCount = 1
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }

        let count = n * n * n
        var rgba = [Float](repeating: 1, count: count * 4)
        cube.rgb.withUnsafeBufferPointer { rgb in
            rgba.withUnsafeMutableBufferPointer { out in
                var src = 0
                var dst = 0
                for _ in 0..<count {
                    out[dst] = rgb[src]
                    out[dst + 1] = rgb[src + 1]
                    out[dst + 2] = rgb[src + 2]
                    out[dst + 3] = 1
                    src += 3
                    dst += 4
                }
            }
        }
        rgba.withUnsafeBytes { raw in
            texture.replace(
                region: MTLRegionMake3D(0, 0, 0, n, n, n),
                mipmapLevel: 0,
                slice: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: n * MemoryLayout<Float>.size * 4,
                bytesPerImage: n * n * MemoryLayout<Float>.size * 4
            )
        }

        lock.lock()
        lutTextures[cube.id] = texture
        if lutTextures.count > 12 {
            lutTextures.removeAll()
            lutTextures[cube.id] = texture
        }
        lock.unlock()
        return texture
    }
}
