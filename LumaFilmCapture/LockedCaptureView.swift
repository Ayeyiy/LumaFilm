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
///
/// On top of the shutter it carries the camera controls people expect on the
/// lock screen: flash, EV, self-timer, zoom stops, front/back flip, film look
/// + strength, film-edge gauge — and a bottom-left thumbnail that opens this
/// session's shots (swipe / pinch-zoom) without unlocking.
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

    // Lock-screen controls
    @State private var timerSeconds = 0
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var showLookPanel = false
    @State private var pinchStartZoom: Double?

    // Session gallery
    @State private var showGallery = false
    @State private var galleryIndex = 0

    private static let amber = Color(hex: "E9A65C")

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
                    shutter()
                }
                .gesture(pinchGesture)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 8)
                if let countdown { countdownBadge(countdown) }
                statusPill
                if showLookPanel { lookPanel }
                toolRow
                LockedZoomBar(camera: camera)
                bottomBar
            }

            if let issue = statusIssue {
                permissionOverlay(issue)
            }

            if showGallery, !readyItems.isEmpty {
                LockedSessionGallery(
                    items: readyItems,
                    index: $galleryIndex,
                    onClose: { withAnimation(.easeIn(duration: 0.18)) { showGallery = false } },
                    onOpenApp: { openMainApp() }
                )
                .transition(.opacity)
                .zIndex(5)
            }
        }
        .statusBarHidden(true)
        .task { await start() }
        .onDisappear {
            noteTask?.cancel()
            countdownTask?.cancel()
            camera.stop()
        }
        .onChange(of: camera.roll.filter { $0.phase == .ready }.count) { _, newValue in
            defer { readyCount = newValue }
            if newValue > readyCount {
                showNote(L("已存入相册", "Saved to Photos"))
            }
        }
        .onChange(of: readyItemsCount) { _, newValue in
            if newValue == 0, showGallery {
                showGallery = false
            } else if newValue > 0, galleryIndex >= newValue {
                galleryIndex = newValue - 1
            }
        }
        .onChange(of: camera.errorMessage) { _, message in
            guard let message, !message.isEmpty else { return }
            showNote(message)
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    showLookPanel.toggle()
                }
                Haptics.selection()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "camera.filters")
                        .font(.system(size: 11, weight: .semibold))
                    Text(lookTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: showLookPanel ? "chevron.down" : "chevron.up")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Capsule().fill(.black.opacity(0.52)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("胶片与强度", "Film and strength")))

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

    // MARK: - Status / countdown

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

    private func countdownBadge(_ value: Int) -> some View {
        Text("\(value)")
            .font(.system(size: 84, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.55), radius: 16, y: 4)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 6)
            .allowsHitTesting(false)
    }

    // MARK: - Film panel (look + strength)

    private var lookPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("胶片", "Film"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { showLookPanel = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(.white.opacity(0.18)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("收起胶片面板", "Close film panel")))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    lookChip(id: nil, title: L("原片", "Original"))
                    ForEach(LUTLibrary.shared.looks) { look in
                        lookChip(id: look.id, title: look.name)
                    }
                }
                .padding(.vertical, 2)
            }

            if settings.primaryLookID != nil {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                    Slider(
                        value: Binding(
                            get: { settings.primaryIntensity },
                            set: { newValue in
                                settings.primaryIntensity = min(max(newValue, 0), 1)
                                applyLook()
                            }
                        ),
                        in: 0...1
                    )
                    .tint(Self.amber)
                    Text("\(Int((settings.primaryIntensity * 100).rounded()))%")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 42, alignment: .trailing)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.black.opacity(0.78))
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func lookChip(id: String?, title: String) -> some View {
        let selected = settings.primaryLookID == id
        return Button {
            selectLook(id)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? Color.black : .white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Capsule().fill(selected ? Self.amber : Color.white.opacity(0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tool row (flash / EV / timer / gauge)

    private var toolRow: some View {
        HStack(spacing: 10) {
            // Flash — bracketed HDR never uses flash.
            Button {
                guard !preferences.hdrEnabled else { return }
                camera.cycleFlash()
            } label: {
                Image(systemName: flashSymbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(preferences.hdrEnabled ? Color.white.opacity(0.4) : Color.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(.black.opacity(0.52)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(preferences.hdrEnabled)
            .accessibilityLabel(Text(L("闪光灯", "Flash")))

            // EV stepper
            HStack(spacing: 0) {
                Button {
                    adjustEV(-0.1)
                } label: {
                    evIcon("minus")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("降低曝光", "Decrease exposure")))

                Text(Fmt.signed(camera.exposureBias, digits: 1))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(abs(camera.exposureBias) > 0.001 ? Self.amber : Color.white)
                    .frame(width: 36)

                Button {
                    adjustEV(0.1)
                } label: {
                    evIcon("plus")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("提高曝光", "Increase exposure")))
            }
            .frame(height: 38)
            .background(Capsule().fill(.black.opacity(0.52)))

            // Self-timer: off → 3 s → 10 s → off
            Button {
                timerSeconds = timerSeconds == 0 ? 3 : (timerSeconds == 3 ? 10 : 0)
                Haptics.selection()
                if timerSeconds == 0 { cancelCountdown() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 14, weight: .semibold))
                    if timerSeconds > 0 {
                        Text("\(timerSeconds)s")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                }
                .foregroundStyle(timerSeconds > 0 ? Color.black : Color.white)
                .padding(.horizontal, timerSeconds > 0 ? 10 : 0)
                .frame(minWidth: 38, minHeight: 38)
                .background(Capsule().fill(timerSeconds > 0 ? Self.amber : Color.black.opacity(0.52)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("定时拍照（关 / 3 秒 / 10 秒）", "Self-timer (off / 3s / 10s)")))

            // Film-edge gauge (画幅 135 / 120)
            Button {
                preferences.filmEdgeGauge = preferences.filmEdgeGauge == "120" ? "135" : "120"
                Haptics.selection()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "film")
                        .font(.system(size: 12, weight: .semibold))
                    Text(preferences.filmEdgeGauge == "120" ? "120" : "135")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(Capsule().fill(.black.opacity(0.52)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .opacity(preferences.filmEdgeEnabled ? 1 : 0.45)
            .accessibilityLabel(Text(L("片边画幅 135 / 120", "Film-edge gauge 135 / 120")))
        }
    }

    private func evIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 38)
            .contentShape(Rectangle())
    }

    private var flashSymbol: String {
        switch camera.flashSetting {
        case .auto: return "bolt.badge.automatic.fill"
        case .on: return "bolt.fill"
        case .off: return "bolt.slash.fill"
        }
    }

    // MARK: - Bottom bar (thumbnail / shutter / flip)

    /// Finished film renders captured in this session, newest first.
    private var readyItems: [CameraModel.RollItem] {
        camera.roll.filter { $0.phase == .ready && ($0.assetIdentifier != nil || $0.reviewImage != nil || $0.thumbnail != nil) }
    }

    private var readyItemsCount: Int { readyItems.count }

    private var bottomBar: some View {
        ZStack {
            shutterButton

            HStack {
                Button {
                    guard !readyItems.isEmpty else { return }
                    galleryIndex = 0
                    withAnimation(.easeOut(duration: 0.18)) { showGallery = true }
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(.black.opacity(0.52))
                        if let latest = readyItems.first {
                            LockedShotThumbnail(item: latest, maxPixel: 200)
                                .frame(width: 50, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        } else {
                            Image(systemName: "photo.on.rectangle")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .frame(width: 50, height: 50)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(.white.opacity(0.2), lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(readyItems.isEmpty)
                .opacity(readyItems.isEmpty ? 0.55 : 1)
                .accessibilityLabel(Text(L("查看本次拍摄的照片", "Review this session's photos")))

                Spacer()

                Button {
                    cancelCountdown()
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
            shutter()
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
        .accessibilityLabel(Text(countdown != nil ? L("取消定时", "Cancel timer") : L("拍摄", "Take photo")))
    }

    // MARK: - Permission / unavailable overlay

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
        applyLook()
        camera.start()
    }

    /// Pushes the current `settings` into the live preview.
    @MainActor
    private func applyLook() {
        camera.syncPreview(settings: settings, cubes: LUTLibrary.shared.resolve(settings))
    }

    // MARK: - Shutter / timer

    /// Entry point for the on-screen shutter and the hardware capture buttons.
    /// A second press while a countdown is running cancels it.
    private func shutter() {
        guard !showGallery else { return }
        if countdownTask != nil {
            cancelCountdown()
            return
        }
        guard camera.status == .running, !camera.isCapturing else { return }
        if timerSeconds > 0 {
            startCountdown()
        } else {
            capture()
        }
    }

    private func startCountdown() {
        countdownTask?.cancel()
        countdown = timerSeconds
        Haptics.selection()
        countdownTask = Task { @MainActor in
            var remaining = timerSeconds
            while remaining > 0 {
                countdown = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled {
                    countdown = nil
                    return
                }
                remaining -= 1
            }
            countdown = nil
            countdownTask = nil
            capture()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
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

    /// Mirrors the app's look switch: picking a look replaces the LUT (and its
    /// tuned exposure); texture stays off; tapping the active look again keeps
    /// the strength the user dialled in. Lock-screen changes are session-only.
    private func selectLook(_ id: String?) {
        settings = cameraLook(bySelecting: id, from: settings)
        applyLook()
        Haptics.selection()
    }

    private func cameraLook(bySelecting id: String?, from base: LookSettings) -> LookSettings {
        guard let id else { return .neutral }
        var next = base
        next.grain = 0
        next.halation = 0
        next.vignette = 0
        next.secondaryLookID = nil
        next.secondaryIntensity = 0.55
        let sameLook = base.primaryLookID == id
        next.primaryLookID = id
        if let look = LUTLibrary.shared.look(for: id), !sameLook {
            next.primaryIntensity = look.defaultIntensity
            next.exposure = look.defaultExposure
        }
        return next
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

    // MARK: - Exposure / zoom gestures

    private func adjustEV(_ delta: Double) {
        camera.setExposureBias(camera.exposureBias + delta)
        Haptics.selection()
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.02)
            .onChanged { value in
                if pinchStartZoom == nil {
                    pinchStartZoom = camera.zoomFactor
                }
                let base = pinchStartZoom ?? 1.0
                camera.setZoom(base * Double(value.magnification))
            }
            .onEnded { _ in
                pinchStartZoom = nil
                Haptics.selection()
            }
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

// MARK: - Zoom stop pills

/// Isolated zoom bar (like the app's `CameraZoomBar`): only this view observes
/// the high-frequency zoom readout, so pinching / switching lenses redraws a
/// few pills instead of the whole lock-screen viewfinder.
private struct LockedZoomBar: View {
    let camera: CameraModel
    @ObservedObject var readout: CameraModel.ZoomReadout

    init(camera: CameraModel) {
        self.camera = camera
        self._readout = ObservedObject(wrappedValue: camera.zoomReadout)
    }

    var body: some View {
        if readout.stops.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(readout.stops, id: \.self) { stop in
                        let active = abs(readout.factor - stop) < 0.06
                        Button {
                            camera.setZoom(stop, snapLens: true)
                            Haptics.selection()
                        } label: {
                            Text(Fmt.zoom(stop))
                                .font(.system(size: 12, weight: active ? .bold : .semibold))
                                .foregroundStyle(active ? Color.black : .white)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(
                                    Capsule().fill(active ? Color(hex: "E9A65C") : Color.black.opacity(0.52))
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 2)
            }
            .padding(.top, 6)
        }
    }
}
