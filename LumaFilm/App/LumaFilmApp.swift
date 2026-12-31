import SwiftUI

@main
struct LumaFilmApp: App {
    @StateObject private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .tint(Palette.amber)
                .preferredColorScheme(app.theme.colorScheme)
        }
    }
}
