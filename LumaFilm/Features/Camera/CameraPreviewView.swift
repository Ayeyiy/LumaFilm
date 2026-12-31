import CoreImage
import ImageIO
import Metal
import MetalKit
import SwiftUI

/// Live viewfinder. An `MTKView` pulls the newest camera frame from
/// `PreviewFrameStore` on every display refresh, runs it through the same
/// `RenderPipeline` used for exports and draws it aspect-fit on a dark canvas.
/// Tap-to-focus is handled by a SwiftUI tap layer in `CameraScreen` above this
/// view, so the UIKit view deliberately stays free of gesture handling.
struct CameraPreviewView: UIViewRepresentable {
    let store: PreviewFrameStore

    func makeUIView(context: Context) -> MetalPreviewView {
        MetalPreviewView(store: store)
    }

    func updateUIView(_ uiView: MetalPreviewView, context: Context) {}
}

final class MetalPreviewView: MTKView {
    private let renderer: PreviewRenderer

    init(store: PreviewFrameStore) {
        renderer = PreviewRenderer(store: store)
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        delegate = renderer
        isPaused = false
        enableSetNeedsDisplay = false
        // Display link ticks at 60 Hz; the renderer skips ticks that carry no
        // new camera frame, so each sensor frame is shown once at the next
        // vsync instead of being sampled on a fixed 30 Hz grid.
        preferredFramesPerSecond = 60
        framebufferOnly = false
        autoResizeDrawable = true
        colorPixelFormat = .bgra8Unorm
        let canvas = MTLClearColor(red: 12.0 / 255.0, green: 12.0 / 255.0, blue: 15.0 / 255.0, alpha: 1)
        clearColor = canvas
        isOpaque = true
        backgroundColor = UIColor(red: 12.0 / 255.0, green: 12.0 / 255.0, blue: 15.0 / 255.0, alpha: 1)
        isUserInteractionEnabled = false
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Draws the processed preview into the MTKView's drawable.
final class PreviewRenderer: NSObject, MTKViewDelegate {
    private let store: PreviewFrameStore
    private let device: MTLDevice?
    private let inputColorSpace: CGColorSpace
    private let commandQueue: MTLCommandQueue?
    /// Contexts cached per colour space (sRGB / Display P3) so switching the
    /// "色彩空间" setting takes effect without recreating Metal state.
    private let contextLock = NSLock()
    private var contexts: [String: CIContext] = [:]
    /// Frames are downscaled to this long edge before the effect pipeline runs
    /// (matches the viewfinder's physical pixels on a 3x display, so the
    /// pipeline never processes more pixels than are actually visible).
    private let previewMaxDimension: CGFloat = 1280
    /// Generation of the last frame rendered; redrawing the same buffer with
    /// the same look only burns GPU time the film strip and zoom need.
    private var lastGeneration: UInt64 = 0

    init(store: PreviewFrameStore) {
        self.store = store
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        commandQueue = device?.makeCommandQueue()
        inputColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        super.init()
    }

    private func context(for spaces: ResolvedColorSpaces) -> CIContext {
        let key = spaces.isWideGamut ? "p3" : "srgb"
        contextLock.lock()
        defer { contextLock.unlock() }
        if let existing = contexts[key] { return existing }
        let created = RenderService.makeContext(device: device, output: spaces.output)
        contexts[key] = created
        return created
    }

    /// The viewfinder drawable is a plain BGRA texture whose layer Core Animation
    /// treats as sRGB, and the camera video buffers are tagged sRGB, so the live
    /// preview always renders in sRGB. The wide-gamut / Display P3 setting
    /// applies to RAW decoding, the darkroom preview, renders and exports.
    private let previewSpaces = ColorSpaceResolver.resolve(.sRGB)

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let commandQueue,
              let snapshot = store.snapshot(),
              snapshot.generation != lastGeneration,
              let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        let drawableSize = view.drawableSize
        guard drawableSize.width > 1, drawableSize.height > 1, let drawable = view.currentDrawable else { return }
        lastGeneration = snapshot.generation

        // Tag the BGRA camera buffer as sRGB: the pipeline's working space is
        // gamma-encoded sRGB, so the buffer's values reach the film LUT lookup
        // unchanged for imported photos / captured stills. The video
        // connection stays unrotated, so apply the portrait rotation (and the
        // front-camera mirror) here — deterministic for every lens and side.
        let spaces = previewSpaces
        let source = CIImage(cvPixelBuffer: snapshot.buffer, options: [.colorSpace: inputColorSpace])
            .oriented(snapshot.orientation)
        let output = RenderPipeline.processPreview(
            source,
            settings: snapshot.settings,
            cubes: snapshot.cubes,
            maxDimension: previewMaxDimension,
            // Keep the LUT pass on its own command buffer. The LUT renderer
            // owns a separate CIContext; sharing this drawable command buffer
            // across both CIContexts and a hand-encoded Metal pass can leave
            // the preview sampling an unfinished LUT texture on some devices.
            // This A/B path waits for the LUT output before the final preview
            // render is encoded below.
            commandBuffer: nil
        )
        let extent = output.extent
        guard extent.width > 1, extent.height > 1 else { return }

        // Aspect-fit inside the drawable, centred. The camera frame is then
        // composited over an opaque canvas that covers the whole drawable:
        // `CIContext.render(_:to:)` only writes the image extent, so without
        // this the parts of a recycled drawable outside the new frame kept
        // pixels from an older frame — visible as overlapping ghost images
        // whenever the frame geometry changed (e.g. while switching lenses).
        let scale = min(drawableSize.width / extent.width, drawableSize.height / extent.height)
        let scaledWidth = extent.width * scale
        let scaledHeight = extent.height * scale
        let translateX = (drawableSize.width - scaledWidth) / 2 - extent.origin.x * scale
        let translateY = (drawableSize.height - scaledHeight) / 2 - extent.origin.y * scale
        let transform = CGAffineTransform(scaleX: scale, y: scale)
            .concatenating(CGAffineTransform(translationX: translateX, y: translateY))
        let placed = output.transformed(by: transform)

        let bounds = CGRect(origin: .zero, size: drawableSize)
        let canvas = CIImage(color: CIColor(red: 12.0 / 255.0, green: 12.0 / 255.0, blue: 15.0 / 255.0, alpha: 1.0))
            .cropped(to: bounds)
        let composed = placed.composited(over: canvas)

        context(for: spaces).render(
            composed,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: bounds,
            colorSpace: spaces.output
        )
        // Keep the frame's CVPixelBuffer alive until the GPU has finished with
        // it; otherwise the capture pool can recycle and overwrite the buffer
        // while the render is still in flight.
        commandBuffer.addCompletedHandler { _ in
            withExtendedLifetime(snapshot) {}
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
