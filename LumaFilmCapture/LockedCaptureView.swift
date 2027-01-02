import AVKit
import LockedCameraCapture
import SwiftUI
import UIKit

/// Lock-screen capture experience: the device stays locked and the extension
/// shoots straight into Photos with the app's film look.
///
/// It reuses the app's `CameraModel` (capture session, ProRAW captures,
/// film-edge compose, Photos save) and the same `PreviewFrameStore` /
/// `MetalPreviewView` / `RenderPipeline` previewer, so a locked capture is
/// pixel-for-pixel the same film render as one taken in the app. The look and
/// the capture format preferences come from the `CameraCaptureIntent` app
/// context that the app mirrors there whenever they change.
///
/// The chrome follows the app's camera screen design (v1.0.38): the same
/// `Palette` tokens in whichever theme the app uses (暗房 / 米白 comes through
/// the app context), a rounded viewfinder matte on the theme canvas, glass
/// pills in the top bar, the film strip, an EV row, a strength sheet, round
/// zoom stops over the preview, and the app's shutter / roll rows. Flash,
/// self-timer, film-edge gauge and the session-only gallery are lock-screen
/// additions styled with the same components.
struct LockedCaptureView: View {
    let session: LockedCameraCaptureSession

    @StateObject private var camera = CameraModel()
    @State private var settings: LookSettings = .cameraDefault
    @State private var preferences = LumaFilmCapturePreferences()
    @State private var themeName = "dark"
    @State private var frameNumber = 1
    @State private var isOpeningApp = false
    @State private var note: String?
    @State private var noteTask: Task<Void, Never>?
    @State private var readyCount = 0

    // Lock-screen controls
    @State private var timerSeconds = 0
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var showIntensity = false
    @State private var pinchStartZoom: Double?
    @State private var focusPoint: CGPoint?
    @State private var focusHideTask: Task<Void, Never>?

    // Session gallery
    @State private var showGallery = false
    @State private var galleryIndex = 0

    /// App theme mirrored through the intent app context: every `Palette`
    /// token is a dynamic colour, so flipping the preferred colour scheme
    /// restyles the whole lock-screen chrome exactly like the app.
    private var theme: AppTheme { AppTheme(rawValue: themeName) ?? .dark }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                viewfinder
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                controls
            }

            if let issue = statusIssue {
                permissionOverlay(issue)
                    .zIndex(2)
            }

            if showIntensity {
                intensityOverlay
                    .zIndex(3)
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
        .preferredColorScheme(theme.colorScheme)
        .statusBarHidden(true)
        .task { await start() }
        .onDisappear {
            noteTask?.cancel()
            countdownTask?.cancel()
            focusHideTask?.cancel()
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
            // Same look pill as the app's viewfinder badge: amber dot, film
            // name + strength, slider glyph. Opens the strength sheet.
            if settings.primaryLookID != nil {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showIntensity = true
                    }
                    Haptics.selection()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Palette.amber)
                            .frame(width: 6, height: 6)
                        Text(lookTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.textPrimary)
                            .lineLimit(1)
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .glassPill()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("调整风格强度", "Adjust look strength")))
            }

            Spacer(minLength: 8)

            Button {
                openMainApp()
            } label: {
                HStack(spacing: 5) {
                    if isOpeningApp {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(Palette.onAccent)
                            .scaleEffect(0.65)
                            .frame(width: 12, height: 12)
                    } else {
                        Image(systemName: "lock.open")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text("LumaFilm")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Palette.onAccent)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .glassPill(tint: Palette.amber, fallbackFill: Palette.amber, fallbackStroke: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("打开 LumaFilm（需要解锁）", "Open LumaFilm (requires unlock)")))
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    // MARK: - Viewfinder

    private var viewfinder: some View {
        GeometryReader { geo in
            let aspect = viewfinderAspect(settings)
            let fitted = fittedSize(aspect: aspect, in: geo.size)
            viewfinderContent
                .frame(width: fitted.width, height: fitted.height)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    private var viewfinderContent: some View {
        ZStack {
            CameraPreviewView(store: camera.previewStore)
                // Hardware shutter: a full press of the Camera Control button
                // (and the Action button / volume keys) exposes a photo exactly
                // like tapping the on-screen shutter. The system delivers
                // capture events only while a capture session is running.
                .onCameraCaptureEvent(isEnabled: camera.status == .running) { event in
                    guard event.phase == .ended else { return }
                    shutter()
                }

            // Tap-to-focus layer above the preview (same idea as the app):
            // taps focus / meter there, pinch keeps zooming.
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 1, coordinateSpace: .local) { location in
                        handleTap(at: location, in: geo.size)
                    }
                    .gesture(pinchGesture)
            }

            if let focusPoint {
                LockedFocusReticle()
                    .position(focusPoint)
            }

            // Subject lock box: follows the native face / body / pet detection
            // the autofocus is currently locked onto (nil when none).
            FocusSubjectOverlay(readout: camera.focusReadout)

            if let countdown {
                countdownBadge(countdown)
            }

            if let text = statusText {
                statusBanner(text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 12)
                    .allowsHitTesting(false)
            }

            // Same placement as the app: the zoom stops sit over the preview
            // at the bottom edge.
            LockedZoomBar(camera: camera)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 12)
        }
    }

    // MARK: - Status / countdown

    private var statusText: String? {
        if camera.isDeveloping { return L("正在冲洗…", "Developing…") }
        return note
    }

    private func statusBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            if camera.isDeveloping {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(Palette.finderText)
                    .scaleEffect(0.6)
                    .frame(width: 12, height: 12)
            }
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.finderText)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .solidPill(fill: Palette.finderFill, stroke: Palette.finderStroke)
        .padding(.horizontal, 24)
        .transition(.opacity)
    }

    private func countdownBadge(_ value: Int) -> some View {
        Text("\(value)")
            .font(.system(size: 84, weight: .bold, design: .rounded))
            .foregroundStyle(Palette.finderText)
            .shadow(color: .black.opacity(0.55), radius: 16, y: 4)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 8) {
            exposureRow
            lookStrip
            toolRow
            shutterRow
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    /// Exposure row in the app's style: "EV" caption, round minus / plus glass
    /// buttons, amber-tinted slider and a monospaced readout that turns amber
    /// whenever the bias is not zero.
    private var exposureRow: some View {
        HStack(spacing: 10) {
            Text("EV")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Palette.textTertiary)

            evStepButton("minus", delta: -0.1)

            Slider(
                value: Binding(
                    get: { camera.exposureBias },
                    set: { camera.setExposureBias($0) }
                ),
                in: -2...2
            )
            .tint(Palette.amber)

            evStepButton("plus", delta: 0.1)

            Text(Fmt.signed(camera.exposureBias, digits: 1))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(abs(camera.exposureBias) > 0.001 ? Palette.amber : Palette.textTertiary)
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 18)
    }

    private func evStepButton(_ systemName: String, delta: Double) -> some View {
        Button {
            camera.setExposureBias(camera.exposureBias + delta)
            Haptics.selection()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.textPrimary)
                .frame(width: 28, height: 28)
                .glassCircle()
                .frame(width: 38, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(delta < 0 ? L("降低曝光", "Decrease exposure") : L("提高曝光", "Increase exposure")))
    }

    /// Film strip identical to the app's `LookStripView`: text chips in glass
    /// capsules, the active look amber-tinted. Lock-screen selections are
    /// session-only and never written back to the app.
    private var lookStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    lookChip(title: L("原片", "Original"), isSelected: settings.primaryLookID == nil) {
                        selectLook(nil)
                    }
                    .id("strip-none")

                    ForEach(LUTLibrary.shared.looks) { look in
                        lookChip(title: look.name, isSelected: settings.primaryLookID == look.id) {
                            selectLook(look.id)
                        }
                        .id("strip-\(look.id)")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
            .frame(height: 40)
            .clipped()
            .onAppear {
                if let id = settings.primaryLookID {
                    proxy.scrollTo("strip-\(id)", anchor: .center)
                }
            }
            .onChange(of: settings.primaryLookID) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("strip-\(id)", anchor: .center)
                }
            }
        }
    }

    private func lookChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? Palette.onAccent : Palette.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .glassPill(
                    tint: isSelected ? Palette.amber : nil,
                    interactive: true,
                    fallbackFill: isSelected ? Palette.amber : Palette.raised,
                    fallbackStroke: !isSelected
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Lock-screen tool row (flash / timer / film-edge gauge)

    private var toolRow: some View {
        HStack(spacing: 10) {
            toolCircle(
                systemName: flashSymbol,
                active: camera.flashSetting == .on,
                label: L("闪光灯", "Flash")
            ) {
                camera.cycleFlash()
                Haptics.selection()
            }

            timerPill
            gaugePill
        }
    }

    private func toolCircle(
        systemName: String,
        active: Bool,
        disabled: Bool = false,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? Palette.onAccent : Palette.textPrimary)
                .frame(width: 40, height: 40)
                .glassCircle(
                    tint: active ? Palette.amber : nil,
                    interactive: !disabled,
                    fallbackFill: active ? Palette.amber : Palette.raised,
                    fallbackStroke: !active
                )
                .opacity(disabled ? 0.35 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(Text(label))
    }

    /// Self-timer: off → 3 s → 10 s → off. Off is a round icon target; active
    /// grows into an amber capsule showing the chosen delay.
    private var timerPill: some View {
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
            .foregroundStyle(timerSeconds > 0 ? Palette.onAccent : Palette.textPrimary)
            .padding(.horizontal, timerSeconds > 0 ? 12 : 0)
            .frame(minWidth: 40, minHeight: 40)
            .glassPill(
                tint: timerSeconds > 0 ? Palette.amber : nil,
                interactive: true,
                fallbackFill: timerSeconds > 0 ? Palette.amber : Palette.raised,
                fallbackStroke: timerSeconds == 0
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(L("定时拍照（关 / 3 秒 / 10 秒）", "Self-timer (off / 3s / 10s)")))
    }

    private var gaugeIs120: Bool { preferences.filmEdgeGauge == "120" }

    /// Film-edge gauge 135 / 120: neutral at the default 135, amber-tinted
    /// when set to 120 (same "modified is amber" convention as the app).
    private var gaugePill: some View {
        Button {
            preferences.filmEdgeGauge = gaugeIs120 ? "135" : "120"
            Haptics.selection()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "film")
                    .font(.system(size: 12, weight: .semibold))
                Text(gaugeIs120 ? "120" : "135")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(gaugeIs120 ? Palette.onAccent : Palette.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .glassPill(
                tint: gaugeIs120 ? Palette.amber : nil,
                interactive: true,
                fallbackFill: gaugeIs120 ? Palette.amber : Palette.raised,
                fallbackStroke: !gaugeIs120
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(preferences.filmEdgeEnabled ? 1 : 0.35)
        .accessibilityLabel(Text(L("片边画幅 135 / 120", "Film-edge gauge 135 / 120")))
    }

    private var flashSymbol: String {
        switch camera.flashSetting {
        case .auto: return "bolt.badge.automatic.fill"
        case .on: return "bolt.fill"
        case .off: return "bolt.slash.fill"
        }
    }

    // MARK: - Shutter row (thumbnail / shutter / flip)

    /// Finished film renders captured in this session, newest first.
    private var readyItems: [CameraModel.RollItem] {
        camera.roll.filter { $0.phase == .ready && ($0.assetIdentifier != nil || $0.reviewImage != nil || $0.thumbnail != nil) }
    }

    private var readyItemsCount: Int { readyItems.count }

    private var shutterRow: some View {
        HStack {
            rollThumbnail

            Spacer()

            shutterButton

            Spacer()

            flipButton
        }
        .padding(.horizontal, 26)
        .padding(.top, 2)
    }

    /// Bottom-left thumbnail, same tile as the app's roll button: the newest
    /// finished render, with a spinner chip while a frame is still developing.
    private var rollThumbnail: some View {
        Button {
            guard !readyItems.isEmpty else { return }
            galleryIndex = 0
            withAnimation(.easeOut(duration: 0.18)) { showGallery = true }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Palette.raised)
                if let latest = readyItems.first {
                    LockedShotThumbnail(item: latest, maxPixel: 300)
                        .frame(width: 50, height: 50)
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Palette.textTertiary)
                }
                if camera.isDeveloping {
                    ZStack {
                        Circle()
                            .fill(Palette.finderFill)
                            .frame(width: 26, height: 26)
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(Palette.finderText)
                            .scaleEffect(0.6)
                    }
                }
            }
            .frame(width: 50, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Palette.hairlineStrong, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(readyItems.isEmpty)
        .accessibilityLabel(Text(L("查看本次拍摄的照片", "Review this session's photos")))
    }

    private var flipButton: some View {
        Button {
            cancelCountdown()
            camera.toggleCamera()
            Haptics.selection()
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .frame(width: 40, height: 40)
                .glassCircle()
                .frame(width: 50, height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(L("切换前后摄像头", "Flip camera")))
    }

    private var shutterButton: some View {
        Button {
            shutter()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(Palette.textPrimary.opacity(0.9), lineWidth: 3.5)
                    .frame(width: 78, height: 78)
                Circle()
                    .fill(camera.isCapturing ? Palette.textTertiary : Palette.textPrimary)
                    .frame(width: 62, height: 62)
                if camera.isCapturing {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(Palette.onAccent)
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

    // MARK: - Strength sheet (same layout as the app's intensity overlay)

    private var intensityOverlay: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture { dismissIntensity() }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Palette.amber)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("风格强度", "Look strength"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Palette.textPrimary)
                        Text(LUTLibrary.shared.title(for: settings.primaryLookID))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(Fmt.percent(settings.primaryIntensity))
                        .font(.system(size: 18, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Palette.amber)
                }

                HStack(spacing: 12) {
                    intensityStepButton("minus") {
                        setIntensity(settings.primaryIntensity - 0.1)
                    }
                    Slider(
                        value: Binding(
                            get: { settings.primaryIntensity },
                            set: { setIntensity($0) }
                        ),
                        in: 0...1
                    )
                    .tint(Palette.amber)
                    intensityStepButton("plus") {
                        setIntensity(settings.primaryIntensity + 0.1)
                    }
                }

                HStack(spacing: 8) {
                    ForEach(intensityPresets, id: \.self) { value in
                        intensityChip(value)
                    }
                }

                HStack(spacing: 10) {
                    Text(L("0% 为原始画面，100% 为完整胶片风格", "0% is the untouched frame, 100% the full film look"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button {
                        dismissIntensity()
                    } label: {
                        Text(L("完成", "Done"))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .background(Capsule().fill(Palette.amber))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .glassRoundedRect(
                cornerRadius: 24,
                fallbackFill: Palette.surface,
                fallbackStrokeColor: Palette.hairlineStrong
            )
            .shadow(color: .black.opacity(0.5), radius: 26, x: 0, y: 12)
            .padding(.horizontal, 20)
        }
        .transition(.opacity)
    }

    private var intensityPresets: [Double] { [0, 0.25, 0.5, 0.75, 1.0] }

    private func intensityChip(_ value: Double) -> some View {
        let active = abs(value - settings.primaryIntensity) < 0.005
        return Button {
            setIntensity(value)
            Haptics.selection()
        } label: {
            Text(Fmt.percent(value))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(active ? Palette.onAccent : Palette.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .glassRoundedRect(
                    cornerRadius: 10,
                    tint: active ? Palette.amber : nil,
                    interactive: true,
                    fallbackFill: active ? Palette.amber : Palette.raised
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func intensityStepButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.textPrimary)
                .frame(width: 30, height: 30)
                .glassCircle()
                .frame(width: 38, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func setIntensity(_ value: Double) {
        settings.primaryIntensity = min(max(value, 0), 1)
        applyLook()
    }

    private func dismissIntensity() {
        withAnimation(.easeOut(duration: 0.16)) { showIntensity = false }
    }

    // MARK: - Permission / unavailable overlay (app status-card style)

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
        ZStack {
            Palette.ink.ignoresSafeArea()

            VStack(spacing: 12) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(Palette.textTertiary)
                Text(L("需要相机权限", "Camera access needed"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 26)
                Button {
                    openMainApp()
                } label: {
                    HStack(spacing: 6) {
                        if isOpeningApp {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(Palette.onAccent)
                                .scaleEffect(0.7)
                        }
                        Text(L("打开 LumaFilm", "Open LumaFilm"))
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Palette.amber))
                }
                .buttonStyle(.plain)
                Text(L("在 App 中允许相机权限后，锁屏即可直接拍摄",
                       "Allow camera access in the app, then shoot right from the lock screen"))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Lifecycle

    /// Loads the look, capture preferences and app theme the app mirrored into
    /// the intent's app context, then starts the shared capture stack.
    @MainActor
    private func start() async {
        if let context = try? await LumaFilmCaptureIntent.appContext {
            if let name = context.theme, !name.isEmpty {
                themeName = name
            }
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
        camera.setFrontMirror(preferences.mirrorFrontCamera ?? true)
        camera.syncLens(LensCatalog.profile(id: preferences.lensID))
        applyLook()
        camera.start()
    }

    /// Pushes the current `settings` into the live preview.
    @MainActor
    private func applyLook() {
        camera.syncPreview(settings: settings, cubes: LUTLibrary.shared.resolve(settings))
    }

    /// Width / height of the frame the shutter will capture (same rule as the
    /// app's camera screen): portrait 3:4 unless the chosen crop ratio says
    /// otherwise.
    private func viewfinderAspect(_ settings: LookSettings) -> CGFloat {
        let base: CGFloat = settings.rotationQuarterTurns % 2 == 0 ? 3.0 / 4.0 : 4.0 / 3.0
        if let ratio = settings.aspectRatio.ratio {
            return CGFloat(ratio)
        }
        return base
    }

    private func fittedSize(aspect: CGFloat, in bounds: CGSize) -> CGSize {
        guard aspect > 0, bounds.width > 1, bounds.height > 1 else { return bounds }
        if bounds.width / bounds.height > aspect {
            return CGSize(width: bounds.height * aspect, height: bounds.height)
        }
        return CGSize(width: bounds.width, height: bounds.width / aspect)
    }

    // MARK: - Shutter / timer

    /// Entry point for the on-screen shutter and the hardware capture buttons.
    /// A second press while a countdown is running cancels it.
    private func shutter() {
        guard !showGallery, !showIntensity else { return }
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
    /// current film look, output format, ProRAW choice and film-edge
    /// settings, then `CameraModel` exposes, develops and saves to Photos.
    private func capture() {
        guard camera.status == .running, !camera.isCapturing else { return }
        let format = ExportFormat(rawValue: preferences.outputFormat) ?? .jpeg
        var shotSettings = settings
        if camera.isUsingFrontCamera && (preferences.mirrorFrontCamera ?? true) {
            // 所见即所得: the mirrored front preview is saved mirrored too.
            shotSettings.flipHorizontal.toggle()
        }
        let request = CaptureRequest(
            settings: shotSettings,
            cubes: LUTLibrary.shared.resolve(shotSettings),
            outputFormat: format,
            outputQuality: format == .heic ? 0.98 : 1.0,
            preferRAW: preferences.preferRAW,
            targetMegapixels: preferences.preferRAW ? preferences.rawMegapixels : preferences.standardMegapixels,
            keepOriginal: preferences.keepOriginal,
            filmEdge: currentFilmEdge(),
            lens: LensCatalog.profile(id: preferences.lensID)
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
        if id == nil {
            withAnimation(.easeOut(duration: 0.16)) { showIntensity = false }
        }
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

    // MARK: - Tap to focus

    /// Tap-to-focus / tap-to-meter inside the viewfinder. `point` is local to
    /// the viewfinder content (`size`), converted to normalised preview units.
    private func handleTap(at point: CGPoint, in size: CGSize) {
        guard camera.status == .running, size.width > 0, size.height > 0 else { return }
        let u = min(max(point.x / size.width, 0), 1)
        let v = min(max(point.y / size.height, 0), 1)
        camera.focus(atPreviewUnit: CGPoint(x: u, y: v))
        Haptics.selection()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
            focusPoint = point
        }
        focusHideTask?.cancel()
        focusHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                focusPoint = nil
            }
        }
    }

    // MARK: - Zoom gesture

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

// MARK: - Tap-to-focus reticle

/// Animated square shown where the person tapped to focus / meter — the same
/// treatment as the app's `FocusReticle`.
private struct LockedFocusReticle: View {
    @State private var settled = false

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .stroke(Palette.amber, lineWidth: 1.6)
            .frame(width: settled ? 64 : 84, height: settled ? 64 : 84)
            .shadow(color: Color.black.opacity(0.45), radius: 3)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.easeOut(duration: 0.2)) { settled = true }
            }
    }
}

// MARK: - Zoom stops (same rounded dial as the app's CameraZoomBar)

/// Isolated zoom bar: only this view observes the high-frequency zoom readout,
/// so pinching / scrubbing redraws the stop circles instead of the whole
/// lock-screen viewfinder. Visuals and log-ruler scrubbing match the app's
/// `ZoomControl`.
private struct LockedZoomBar: View {
    let camera: CameraModel
    @ObservedObject var readout: CameraModel.ZoomReadout

    @State private var tickedStopIndex: Int?
    @State private var scrubLog: Double?
    @State private var scrubLastX: Double?
    @State private var scrubStartX: Double?

    init(camera: CameraModel) {
        self.camera = camera
        self._readout = ObservedObject(wrappedValue: camera.zoomReadout)
    }

    private var activeStop: Double? {
        readout.stops.first { abs($0 - readout.factor) < 0.005 }
    }

    private var isScrubbing: Bool { scrubLog != nil }

    /// Highlighted circle: the exact stop when resting on one, otherwise the
    /// nearest stop to the live zoom (same rule as the app's zoom dial).
    private var highlightedStop: Double? {
        if let activeStop { return activeStop }
        guard !readout.stops.isEmpty else { return nil }
        let current = log2(max(readout.factor, 0.0001))
        return readout.stops.min { abs(log2($0) - current) < abs(log2($1) - current) }
    }

    private var showsLiveValue: Bool { isScrubbing || activeStop == nil }

    var body: some View {
        if readout.stops.count > 1 {
            GeometryReader { geo in
                let scale = LockedZoomScale(stops: readout.stops, width: Double(max(geo.size.width, 1)))
                HStack(spacing: LockedZoomScale.spacing) {
                    ForEach(readout.stops, id: \.self) { stop in
                        stopButton(stop)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .simultaneousGesture(scrubGesture(scale: scale))
            }
            .frame(height: LockedZoomScale.diameter)
            .animation(.easeOut(duration: 0.14), value: highlightedStop)
        }
    }

    private func stopButton(_ stop: Double) -> some View {
        let highlighted = highlightedStop == stop
        let label = (highlighted && showsLiveValue) ? Fmt.zoom(readout.factor) : Fmt.zoom(stop)
        return Button {
            camera.setZoom(stop, snapLens: true)
            Haptics.selection()
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(highlighted ? Palette.onAccent : Palette.finderText)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: LockedZoomScale.diameter, height: LockedZoomScale.diameter)
                .background(Circle().fill(highlighted ? Palette.amber : Palette.finderFill))
                .overlay(
                    Circle().strokeBorder(
                        highlighted ? Color.clear : Palette.finderStroke,
                        lineWidth: 1
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(L("变焦 \(Fmt.zoom(stop))", "Zoom \(Fmt.zoom(stop))")))
    }

    /// Relative stepless zoom on a log ruler: horizontal travel of the finger
    /// moves zoom by that pill's log step, independent of where the drag
    /// started. Releasing leaves the zoom between stops; taps on a circle snap.
    private func scrubGesture(scale: LockedZoomScale) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .onChanged { value in
                guard scale.logStops.count > 1 else { return }
                let x = Double(value.location.x)
                let startX = Double(value.startLocation.x)
                guard let previousLog = scrubLog, let previousX = scrubLastX,
                      let trackedStartX = scrubStartX, abs(trackedStartX - startX) < 0.5 else {
                    scrubLog = min(max(log2(max(camera.zoomFactor, 0.0001)), scale.minLog), scale.maxLog)
                    scrubLastX = x
                    scrubStartX = startX
                    return
                }
                scrubLastX = x
                let delta = scale.logPosition(at: x) - scale.logPosition(at: previousX)
                let logZoom = min(max(previousLog + delta, scale.minLog), scale.maxLog)
                scrubLog = logZoom
                guard logZoom != previousLog else { return }
                camera.setZoom(pow(2.0, logZoom))
                tickIfNeeded(from: previousLog, to: logZoom)
            }
            .onEnded { _ in
                scrubLog = nil
                scrubLastX = nil
                scrubStartX = nil
                tickedStopIndex = nil
            }
    }

    private func tickIfNeeded(from previousLog: Double, to logZoom: Double) {
        guard !readout.stops.isEmpty else { return }
        let logs = readout.stops.map { log2(max($0, 0.0001)) }
        if let index = tickedStopIndex, index < logs.count, abs(logs[index] - logZoom) > 0.04 {
            tickedStopIndex = nil
        }
        let crossed = logs.indices
            .filter { index in
                let stopLog = logs[index]
                return (previousLog < stopLog && logZoom >= stopLog)
                    || (previousLog > stopLog && logZoom <= stopLog)
            }
            .min { abs(logs[$0] - logZoom) < abs(logs[$1] - logZoom) }
        if let crossed, tickedStopIndex != crossed {
            tickedStopIndex = crossed
            Haptics.selection()
        }
    }
}

/// Log-space geometry of the zoom stop row (ported from the app's
/// `ZoomStopScale`).
private struct LockedZoomScale {
    static let diameter: CGFloat = 38
    static let spacing: CGFloat = 8

    let logStops: [Double]
    let centers: [Double]
    let minLog: Double
    let maxLog: Double

    init(stops: [Double], width: Double) {
        let logs = stops.map { log2(max($0, 0.0001)) }
        let count = stops.count
        let d = Double(Self.diameter)
        let spacing = Double(Self.spacing)
        let total = d * Double(count) + spacing * Double(max(count - 1, 0))
        let start = max(0, (width - total) / 2) + d / 2
        let pitch = d + spacing
        self.logStops = logs
        self.centers = (0..<count).map { start + Double($0) * pitch }
        self.minLog = logs.first ?? 0
        self.maxLog = logs.last ?? 0
    }

    /// log2(zoom) corresponding to a horizontal position in the row.
    func logPosition(at x: Double) -> Double {
        let count = logStops.count
        guard count > 1 else { return logStops.first ?? 0 }
        if x <= centers[0] {
            let slope = (logStops[1] - logStops[0]) / max(centers[1] - centers[0], 0.001)
            return logStops[0] + (x - centers[0]) * slope
        }
        let last = count - 1
        if x >= centers[last] {
            let slope = (logStops[last] - logStops[last - 1]) / max(centers[last] - centers[last - 1], 0.001)
            return logStops[last] + (x - centers[last]) * slope
        }
        for index in 0..<last where x <= centers[index + 1] {
            let span = max(centers[index + 1] - centers[index], 0.001)
            let t = (x - centers[index]) / span
            return logStops[index] + (logStops[index + 1] - logStops[index]) * t
        }
        return logStops[last]
    }
}
