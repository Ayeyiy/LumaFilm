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

/// Capture preferences the app hands to the Locked Camera Capture extension.
///
/// The extension runs in its own container and cannot read the app's
/// `UserDefaults`, so the app mirrors the capture format / film-edge choices
/// here through the intent's `appContext` (capped at 4 KB by the system).
struct LumaFilmCapturePreferences: Codable, Sendable, Equatable {
    /// `ExportFormat` raw value: "jpeg" / "heic" / "png".
    var outputFormat: String = "jpeg"
    /// Shoot Apple ProRAW DNG when the active lens supports it.
    var preferRAW: Bool = true
    /// Explicit ProRAW resolution choice in MP (0 = largest bucket).
    var rawMegapixels: Int = 0
    /// Explicit standard resolution choice in MP (0 = largest bucket).
    var standardMegapixels: Int = 0
    /// Save the untouched original next to the film render.
    var keepOriginal: Bool = true
    /// Film-edge (片边) treatment on the film render.
    var filmEdgeEnabled: Bool = true
    /// `FilmEdgeSettings.Gauge` raw value: "135" / "120".
    var filmEdgeGauge: String = "135"
    var filmEdgeDate: Bool = false
    /// Rolling frame number (1…36) the next shot prints on the edge.
    var frameNumber: Int = 1
    /// Mirror the front-camera preview and saved render (app's 前置镜头镜像).
    /// Optional so app contexts written by older versions (without the key)
    /// still decode; nil is treated as true.
    var mirrorFrontCamera: Bool? = nil
    /// Selected vintage-lens profile id ("helios44", …); nil = standard lens.
    var lensID: String? = nil
}

/// State passed from the app to the capture extension through the
/// `CameraCaptureIntent` `appContext`.
struct LumaFilmCaptureContext: Codable, Sendable {
    /// JSON-encoded `LookSettings`: the app's current viewfinder look, so a
    /// lock-screen capture uses exactly the same film, strength and effects.
    var lookSettingsJSON: Data? = nil
    var preferences: LumaFilmCapturePreferences? = nil
    /// `AppTheme` raw value ("dark" / "cream"): the lock-screen chrome uses
    /// the app's `Palette` tokens, so it follows the app's active theme.
    var theme: String? = nil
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
    ///
    /// While the device is locked the system starts the capture extension
    /// instead, which shoots without unlocking (see `LockedCaptureView`);
    /// `appContext` is how it receives the current look and capture
    /// preferences.
    @MainActor
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: LumaFilmCameraControlLaunch.pendingKey)
        NotificationCenter.default.post(name: LumaFilmCameraControlLaunch.didRequestNotification, object: nil)
        return .result()
    }
}
