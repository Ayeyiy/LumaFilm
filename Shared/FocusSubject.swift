import SwiftUI

/// A subject the camera's autofocus is currently locked onto.
///
/// Produced from the native `AVCaptureMetadataOutput` detections (face, human
/// body, cat / dog) — see `CameraModel.processMetadata(_:now:)`.
struct FocusSubject: Equatable {
    enum Kind: String, Equatable {
        /// A detected face — highest priority.
        case face
        /// A human body (full body or upper body).
        case person
        /// A cat or dog (body, plus head on iOS 26+).
        case animal
    }

    let kind: Kind
    /// Normalised rectangle in portrait viewfinder coordinates: x → right,
    /// y → down, both 0…1 (front-camera mirroring already applied).
    let rect: CGRect
}

/// High-frequency subject-lock readout. Observed only by
/// `FocusSubjectOverlay`, so detection updates redraw one stroked box instead
/// of re-rendering the whole camera screen.
final class FocusSubjectReadout: ObservableObject {
    @Published var subject: FocusSubject?
}

/// Amber rounded box drawn around the locked subject — the same visual
/// language as the app's tap-to-focus `FocusReticle`.
struct FocusSubjectOverlay: View {
    @ObservedObject var readout: FocusSubjectReadout

    var body: some View {
        GeometryReader { geo in
            if let subject = readout.subject {
                let r = CGRect(
                    x: subject.rect.minX * geo.size.width,
                    y: subject.rect.minY * geo.size.height,
                    width: max(subject.rect.width * geo.size.width, 26),
                    height: max(subject.rect.height * geo.size.height, 26)
                )
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Palette.amber, lineWidth: 1.6)
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
                    .shadow(color: Color.black.opacity(0.4), radius: 2)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: readout.subject)
        .allowsHitTesting(false)
    }
}
