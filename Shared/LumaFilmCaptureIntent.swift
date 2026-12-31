import AppIntents
import Foundation

/// Names shared between the intent and the app UI for a launch from the
/// Camera Control button.
///
/// Not gated on iOS 18: the app target still deploys to iOS 17 and reads the
/// pending flag / observes the notification in `RootView` and `AppModel`.
enum LumaFilmCameraControlLaunch {
    /// `UserDefaults` flag set by `LumaFilmCaptureIntent.perform()` when the
    /// system launches the app (device unlocked); the app consumes it and
    /// brings the viewfinder tab to the front.
    static let pendingKey = "camera.pendingCameraControlLaunch"

    /// Posted in-process by the intent so an app that is already running
    /// reacts immediately instead of waiting for the next scene activation.
    static let didRequestNotification = Notification.Name("com.lumafilm.app.cameraControlLaunch")
}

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

    /// Invoked when the Camera Control button launches LumaFilm while the
    /// device is unlocked. The system opens the app for us; leave a flag (and
    /// a notification for a warm app) so the UI switches to the viewfinder
    /// tab and starts the capture session, ready for the next button press to
    /// shoot (`CameraScreen` handles `onCameraCaptureEvent`).
    @MainActor
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: LumaFilmCameraControlLaunch.pendingKey)
        NotificationCenter.default.post(name: LumaFilmCameraControlLaunch.didRequestNotification, object: nil)
        return .result()
    }
}
