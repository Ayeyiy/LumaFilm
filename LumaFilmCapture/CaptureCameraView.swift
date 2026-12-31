import AVFoundation
import AVKit
import Combine
import SwiftUI
import UIKit

/// Owns the capture session shown behind the launch hand-off in the Locked
/// Camera Capture extension. The session only needs to be live: the system
/// terminates a capture extension that has no active camera view using
/// `AVCaptureEventInteraction`, and inherits camera permission from the app.
final class CaptureCameraController: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.lumafilm.capture.extension.session")
    private var isConfigured = false

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard granted else { return }
                self?.configureAndRun()
            }
        default:
            break
        }
    }

    func stop() {
        let session = self.session
        queue.async {
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configureAndRun() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                    ?? AVCaptureDevice.default(for: .video)
                if let device, let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                self.session.commitConfiguration()
                self.isConfigured = true
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }
}

/// Live camera preview (AVCaptureVideoPreviewLayer) plus `AVCaptureEventInteraction`,
/// so a Camera Control press triggers `onCaptureButton`. When the system asks
/// whether the extension has an active camera view, this is it.
struct CapturePreviewView: UIViewRepresentable {
    let controller: CaptureCameraController
    let onCaptureButton: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.backgroundColor = .black
        view.previewLayer.session = controller.session
        view.previewLayer.videoGravity = .resizeAspectFill
        context.coordinator.onCaptureButton = onCaptureButton
        let handler: (AVCaptureEvent) -> Void = { event in
            guard event.phase == .ended else { return }
            DispatchQueue.main.async {
                context.coordinator.onCaptureButton?()
            }
        }
        let interaction = AVCaptureEventInteraction(primary: handler, secondary: handler)
        view.addInteraction(interaction)
        context.coordinator.interaction = interaction
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        context.coordinator.onCaptureButton = onCaptureButton
        if uiView.previewLayer.session !== controller.session {
            uiView.previewLayer.session = controller.session
        }
    }

    final class Coordinator {
        var interaction: AVCaptureEventInteraction?
        var onCaptureButton: (() -> Void)?
    }
}

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }
}
