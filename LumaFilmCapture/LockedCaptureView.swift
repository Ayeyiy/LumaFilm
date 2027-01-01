import AVKit
import LockedCameraCapture
import SwiftUI
import UIKit

/// Lock-screen capture experience: the device stays locked and the extension
/// shoots straight into Photos with the app's film look.
///
/// It reuses the app's `CameraModel` (capture session, ProRAW / HDR brackets,
/// film-edge compose, Photos save) and the same `PreviewFrameStore` /
/// `MetalPreviewView` / `RenderPipeline` previewer, so a locked capture is
/// pixel-for-pixel the same film render as one taken in the app. The look and
/// the capture format preferences come from the `CameraCaptureIntent` app
/// context that the app mirrors there whenever they change.
struct LockedCaptureView: View {
    let session: LockedCameraCaptureSession

    @StateObject private var camera = CameraModel()
    @State private var settings: LookSettings = .cameraDefault
    @State private var preferences = LumaFilmCapturePreferences()
    @State private var frameNumber = 1
    @State private var isOpeningApp = false
    @State private var note: String?
    @State private var noteTask: Task<Void, Never>?
    @State private var readyCount = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            CameraPreviewView(store: camera.previewStore)
                // Hardware shutter: a full press of the Camera Control button
                // (and the Action button / volume keys) exposes a photo exactly
                // like tapping the on-screen shutter. The system delivers
                // capture events only while a capture session is running.
                .onCameraCaptureEvent(isEnabled: camera.status == .running) { event in
                    guard event.phase == .ended else { return }
                    capture()
                }
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer()
                statusPill
                bottomBar
            }

            if let issue = statusIssue {
                permissionOverlay(issue)
            }
        }
        .statusBarHidden(true)
        .task { await start() }
        .onDisappear {
            noteTask?.cancel()
            camera.stop()
        }
        .onChange(of: camera.roll.filter { $0.phase == .ready }.count) { _, newValue in
            defer { readyCount = newValue }
            if newValue > readyCount {
                showNote(L("已存入相册", "Saved to Photos"))
            }
        }
        .onChange(of: camera.errorMessage) { _, message in
            guard let message, !message.isEmpty else { return }
            showNote(message)
        }
    }

    // MARK: - Overlay chrome

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "camera.filters")
                    .font(.system(size: 11, weight: .semibold))
                Text(lookTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(.black.opacity(0.52)))

            Spacer(minLength: 8)

            Button {
                openMainApp()
            } label: {
                HStack(spacing: 5) {
                    if isOpeningApp {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .scaleEffect(0.65)
                            .frame(width: 12, height: 12)
                    } else {
                        Image(systemName: "lock.open")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text("LumaFilm")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Capsule().fill(.black.opacity(0.52)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("打开 LumaFilm（需要解锁）", "Open LumaFilm (requires unlock)")))
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private var statusText: String? {
        if camera.isDeveloping { return L("正在冲洗…", "Developing…") }
        return note
    }

    private var statusPill: some View {
        VStack {
            if let text = statusText {
                Text(text)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.black.opacity(0.62)))
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
    }

    private var bottomBar: some View {
        ZStack {
            shutterButton

            HStack {
                Spacer()
                Button {
                    camera.toggleCamera()
                    Haptics.selection()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 50, height: 50)
                        .background(Circle().fill(.black.opacity(0.52)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("切换前后摄像头", "Flip camera")))
            }
            .padding(.horizontal, 26)
        }
        .padding(.top, 6)
        .padding(.bottom, 22)
    }

    private var shutterButton: some View {
        Button {
            capture()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(.white.opacity(0.9), lineWidth: 3.5)
                    .frame(width: 78, height: 78)
                Circle()
                    .fill(camera.isCapturing ? Color.white.opacity(0.45) : Color.white)
                    .frame(width: 62, height: 62)
                if camera.isCapturing {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.black)
                }
            }
            .scaleEffect(camera.isCapturing ? 0.94 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: camera.isCapturing)
        }
        .buttonStyle(.plain)
        .disabled(camera.status != .running || camera.isCapturing)
        .opacity(camera.status == .running ? 1 : 0.4)
        .accessibilityLabel(Text(L("拍摄", "Take photo")))
    }

    private var statusIssue: String? {
        switch camera.status {
        case .unauthorized:
            return L("LumaFilm 还没有相机权限，请先打开 App 授权。",
                     "LumaFilm doesn't have camera access yet. Open the app to allow it.")
        case .unavailable(let message):
            return message
        default:
            return nil
        }
    }

    private func permissionOverlay(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
            Text("LumaFilm")
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                openMainApp()
            } label: {
                Label(L("打开 LumaFilm", "Open LumaFilm"), systemImage: "arrow.up.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(.plain)
        }
        .padding(24)
        .frame(maxWidth: 300)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.black.opacity(0.72))
        )
        .padding(28)
    }

    // MARK: - Lifecycle

    /// Loads the look + capture preferences the app mirrored into the intent's
    /// app context, then starts the shared capture stack.
    @MainActor
    private func start() async {
        if let context = try? await LumaFilmCaptureIntent.appContext {
            if let data = context.lookSettingsJSON,
               let decoded = try? JSONDecoder().decode(LookSettings.self, from: data) {
                settings = decoded
            }
            if let prefs = context.preferences {
                preferences = prefs
                frameNumber = min(max(prefs.frameNumber, 1), 36)
            }
        }
        camera.setHighResolutionMode(false)
        camera.syncPreview(settings: settings, cubes: LUTLibrary.shared.resolve(settings))
        camera.start()
    }

    // MARK: - Capture

    /// Same path as the app's on-screen shutter: one `CaptureRequest` with the
    /// current film look, output format, ProRAW / HDR choice and film-edge
    /// settings, then `CameraModel` exposes, develops and saves to Photos.
    private func capture() {
        guard camera.status == .running, !camera.isCapturing else { return }
        let format = ExportFormat(rawValue: preferences.outputFormat) ?? .jpeg
        let request = CaptureRequest(
            settings: settings,
            cubes: LUTLibrary.shared.resolve(settings),
            outputFormat: format,
            outputQuality: format == .heic ? 0.98 : 1.0,
            preferRAW: preferences.preferRAW && !preferences.hdrEnabled,
            targetMegapixels: preferences.hdrEnabled
                ? CameraModel.hdrMegapixels
                : (preferences.preferRAW ? preferences.rawMegapixels : preferences.standardMegapixels),
            keepOriginal: preferences.keepOriginal,
            useHDR: preferences.hdrEnabled,
            filmEdge: currentFilmEdge()
        )
        if preferences.filmEdgeEnabled {
            frameNumber = frameNumber >= 36 ? 1 : frameNumber + 1
        }
        camera.capturePhoto(request)
    }

    // MARK: - Film look & edge

    private var lookTitle: String {
        guard let id = settings.primaryLookID, let look = LUTLibrary.shared.look(for: id) else {
            return L("原片", "Original")
        }
        let percent = Int((settings.primaryIntensity * 100).rounded())
        return "\(look.name) · \(percent)%"
    }

    private static let edgeDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yy MM dd"
        return formatter
    }()

    private var edgeBrand: String {
        guard let id = settings.primaryLookID, let look = LUTLibrary.shared.look(for: id) else { return "" }
        return look.brand.uppercased()
    }

    private var edgeImprint: String {
        if let id = settings.primaryLookID, let look = LUTLibrary.shared.look(for: id) {
            let name = look.name.uppercased()
            if !name.isEmpty { return name }
        }
        return "LUMAFILM 400"
    }

    private func currentFilmEdge() -> FilmEdgeSettings? {
        guard preferences.filmEdgeEnabled else { return nil }
        var edge = FilmEdgeSettings()
        edge.enabled = true
        edge.gauge = FilmEdgeSettings.Gauge(rawValue: preferences.filmEdgeGauge) ?? .film135
        edge.edgeBrand = edgeBrand
        edge.edgeText = edgeImprint
        edge.showFrameNumber = true
        edge.frameNumber = frameNumber
        edge.showDate = preferences.filmEdgeDate
        edge.dateText = Self.edgeDateFormatter.string(from: Date())
        return edge
    }

    // MARK: - Actions

    /// Asks the system to open the containing app. While the device is locked
    /// the system authenticates the person first (Face ID / passcode) and then
    /// launches LumaFilm; the capture extension stays usable if they cancel.
    private func openMainApp() {
        guard !isOpeningApp else { return }
        isOpeningApp = true
        let activity = NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture)
        Task { @MainActor in
            do {
                try await session.openApplication(for: activity)
            } catch {
                showNote(L("需要解锁后才能打开 LumaFilm", "Unlock to open LumaFilm"))
            }
            isOpeningApp = false
        }
    }

    private func showNote(_ text: String) {
        noteTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) { note = text }
        noteTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { note = nil }
        }
    }
}
