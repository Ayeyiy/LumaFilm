import AppIntents
import Foundation

/// App context shared between LumaFilm and its Locked Camera Capture extension.
///
/// Kept deliberately dependency-free: this file is compiled into both the app
/// target and the `LumaFilmCapture` extension target.
@available(iOS 18.0, *)
struct LumaFilmCaptureContext: Codable, Sendable {
    /// Identifier of the film look selected last in the app (for example
    /// `portra400`), so a capture started from the Camera Control button can
    /// begin with the same look.
    var lookID: String?
}

/// The `CameraCaptureIntent` that registers LumaFilm as a Camera Control
/// launch target.
///
/// The system builds the "Launch Camera" list under
/// Settings → Camera → Camera Control from the `CameraCaptureIntent`
/// metadata embedded in the app binary (extracted by Xcode's App Intents
/// metadata processor). A Locked Camera Capture extension alone is not
/// enough: without an intent the app never shows up in that list, which is
/// why v1.0.32 (extension only) was missing from it.
///
/// Apple's guidance is to include this intent in the app target, the capture
/// extension target and (when present) the control widget extension target.
/// It must not reference app-only types — the extension compiles it too.
@available(iOS 18.0, *)
struct LumaFilmCaptureIntent: CameraCaptureIntent {
    typealias AppContext = LumaFilmCaptureContext

    static let title: LocalizedStringResource = "LumaFilm"
    static let description: IntentDescription = IntentDescription("用 LumaFilm 的胶片色彩直接开始拍摄。")

    /// Invoked when LumaFilm is launched from the Camera Control button while
    /// the device is unlocked. The app opens straight into its viewfinder, so
    /// there is nothing else to do here.
    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}
