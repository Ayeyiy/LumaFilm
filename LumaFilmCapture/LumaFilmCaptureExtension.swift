import Foundation
import LockedCameraCapture
import SwiftUI

/// Entry point of the Locked Camera Capture extension.
///
/// Shipping this extension is what makes LumaFilm selectable under
/// Settings → Camera → Camera Control → Launch Camera and launchable from the
/// Camera Control button (iPhone 16 and later). Apple's rules for the picker:
/// the app must embed a `com.apple.securecapture` ExtensionKit extension and
/// already hold camera permission.
@main
struct LumaFilmCaptureExtension: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            CaptureLaunchView(session: session)
        }
    }
}

/// The extension's job is to hand off to the main app as fast as possible.
///
/// It keeps a live camera preview behind the hand-off — the system terminates
/// a capture extension that doesn't present an active camera view wired to
/// `AVCaptureEventInteraction` — while `openApplication(for:)` asks the system
/// to bring LumaFilm to the foreground (asking for Face ID / passcode first
/// when the device is locked). Pressing the Camera Control button in the
/// extension, or the button below, retries the hand-off.
struct CaptureLaunchView: View {
    let session: LockedCameraCaptureSession
    @StateObject private var camera = CaptureCameraController()
    @State private var isLaunching = false
    @State private var launchFailed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CapturePreviewView(controller: camera) {
                launchMainApp()
            }
            .ignoresSafeArea()

            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "camera.aperture")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.white)
                Text("LumaFilm")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(statusText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                Button {
                    launchMainApp()
                } label: {
                    Label("打开 LumaFilm", systemImage: "arrow.up.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 42)
        }
        .environment(\.scenePhase, .active)
        .onAppear {
            camera.start()
            launchMainApp()
        }
        .onDisappear {
            camera.stop()
        }
    }

    private var statusText: String {
        if isLaunching { return "正在打开 LumaFilm…" }
        if launchFailed { return "无法自动打开，请点下方按钮重试" }
        return "轻点下方按钮打开 LumaFilm"
    }

    /// Asks the system to open the containing app. On a locked device the
    /// system authenticates the person first and then launches LumaFilm.
    private func launchMainApp() {
        guard !isLaunching else { return }
        isLaunching = true
        launchFailed = false
        let activity = NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture)
        Task {
            do {
                try await session.openApplication(for: activity)
                await MainActor.run { isLaunching = false }
            } catch {
                await MainActor.run {
                    isLaunching = false
                    launchFailed = true
                }
            }
        }
    }
}
