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
        .preferredColorScheme(.dark)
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
    }
}
