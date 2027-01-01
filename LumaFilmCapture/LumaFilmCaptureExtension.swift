import Foundation
import LockedCameraCapture
import SwiftUI

/// Entry point of the Locked Camera Capture extension.
///
/// This is what the system starts when the Camera Control button launches
/// LumaFilm while the device is **locked**. It is a full capture experience
/// now — live film-look viewfinder, on-screen and hardware shutter, saves
/// straight to Photos while the device stays locked — reusing the app's own
/// `CameraModel` and film render pipeline. Unlocking is only needed to jump
/// into the full app (top-right button → `openApplication`).
///
/// The extension inherits the app's camera and Photos permissions; it cannot
/// use the network or share the app's container. Look + capture preferences
/// arrive through the `CameraCaptureIntent` app context that the app mirrors
/// there (see `AppModel.syncLockedCaptureContext()`).
@main
struct LumaFilmCaptureExtension: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            LockedCaptureView(session: session)
        }
    }
}
