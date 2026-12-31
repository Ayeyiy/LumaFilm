import LockedCameraCapture
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $app.tab) {
            CameraScreen()
                .tabItem { Label(L("相机", "Camera"), systemImage: "camera.fill") }
                .tag(AppTab.camera)

            EditorScreen()
                .tabItem { Label(L("暗房", "Darkroom"), systemImage: "slider.horizontal.3") }
                .tag(AppTab.editor)

            LooksScreen()
                .tabItem { Label(L("胶片", "Looks"), systemImage: "square.stack.3d.down.right.fill") }
                .tag(AppTab.looks)

            SettingsScreen()
                .tabItem { Label(L("设置", "Settings"), systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
        .tint(Palette.amber)
        .onAppear {
            // Pick up a Camera Control launch flag that was written before
            // the scene came up.
            app.consumeCameraControlLaunch()
        }
        .onChange(of: app.tab) { _, newTab in
            // Only the camera tab keeps the capture session running.
            if newTab == .camera {
                app.camera.start()
            } else {
                app.camera.stop()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // A Camera Control / capture-extension launch may have landed
                // while the app was still starting; consume the flag on every
                // activation so the viewfinder is what people come back to.
                app.consumeCameraControlLaunch()
                if app.tab == .camera {
                    app.camera.start()
                }
            } else {
                app.camera.stop()
            }
        }
        .onChange(of: app.library.revision) { _, _ in
            app.libraryDidChange()
        }
        // Unlocked Camera Control launch: the system ran our CameraCaptureIntent
        // in this process; it leaves a flag and posts this notification.
        .onReceive(NotificationCenter.default.publisher(for: LumaFilmCameraControlLaunch.didRequestNotification)) { _ in
            app.consumeCameraControlLaunch()
        }
        // Locked Camera Control launch: the capture extension hands off to the
        // app with NSUserActivityTypeLockedCameraCapture after authentication.
        .modifier(LockedCaptureHandoffModifier {
            app.handleCameraControlLaunch()
        })
    }
}

/// Routes the capture extension's `NSUserActivityTypeLockedCameraCapture`
/// hand-off to the viewfinder. The constant exists from iOS 18 only, while
/// the app still deploys to iOS 17, so the modifier is availability-gated.
private struct LockedCaptureHandoffModifier: ViewModifier {
    let onHandoff: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onContinueUserActivity(NSUserActivityTypeLockedCameraCapture) { _ in
                onHandoff()
            }
        } else {
            content
        }
    }
}
