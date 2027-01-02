import AVKit
import SwiftUI
import UIKit

/// The viewfinder: live LUT preview, lens switcher, exposure compensation,
/// film strip and shutter. Portrait-only, matching the locked capture connections.
struct CameraScreen: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage("camera.showGrid") private var showGrid = true
    /// Default on: shoot Apple ProRAW DNG wherever the active lens supports it.
    @AppStorage("capture.preferProRAW") private var preferProRAW = true
    /// Explicit resolution choice for ProRAW (12 / 48 MP) and standard
    /// (12 / 24 MP) captures; 0 = the lens's largest bucket.
    @AppStorage("capture.rawMegapixels") private var rawMegapixelsChoice = 0
    @AppStorage("capture.standardMegapixels") private var standardMegapixelsChoice = 0
    /// Film-render format for saved captures. Default is JPEG at quality 1.0.
    @AppStorage("capture.outputFormat") private var outputFormatRaw = ExportFormat.jpeg.rawValue
    /// Default on: the untouched ProRAW DNG (or standard capture) is saved next
    /// to the film render so every shot keeps its lossless negative.
    @AppStorage("capture.keepOriginal") private var keepOriginal = true
    /// 片边 (film edge): the saved film render is placed on a stylised film
    /// strip (black base, orange edge print, frame numbers, start markers,
    /// optional date).
    @AppStorage("capture.filmEdgeEnabled") private var filmEdgeEnabled = true
    @AppStorage("capture.filmEdgeGauge") private var filmEdgeGaugeRaw = FilmEdgeSettings.Gauge.film135.rawValue
    @AppStorage("capture.filmEdgeDate") private var filmEdgeDate = false
    /// Rolling frame number on the strip edge (1…36, wraps).
    @AppStorage("capture.filmEdgeFrame") private var filmEdgeFrame = 1
    /// Self-timer delay before a shutter press fires: 0 (off) / 3 / 10 s.
    @AppStorage("camera.selfTimerSeconds") private var timerSeconds = 0
    /// Mirror the front-camera preview and the saved front render (default on:
    /// what you see in the selfie viewfinder is saved). Applies to the front
    /// camera only; the back camera is never mirrored.
    @AppStorage("camera.mirrorFrontCamera") private var mirrorFrontCamera = true

    @State private var focusPoint: CGPoint?
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var focusHideTask: Task<Void, Never>?
    @State private var pinchStartZoom: Double?
    @State private var showRoll = false
    @State private var showPresets = false
    @State private var showFormatMenu = false
    @State private var showIntensity = false
    @State private var showLensPicker = false

    private var camera: CameraModel { app.camera }
    private var settings: LookSettings { app.cameraSettings }
    private var library: LUTLibrary { app.library }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                viewfinder
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                controls
            }
            if showFormatMenu {
                formatMenuOverlay
                    .zIndex(2)
            }
            if showIntensity {
                intensityOverlay
                    .zIndex(3)
            }
            if showLensPicker {
                lensPickerOverlay
                    .zIndex(4)
            }
        }
        .sheet(isPresented: $showRoll) {
            CaptureRollSheet(camera: camera)
        }
        .sheet(isPresented: $showPresets) {
            CameraPresetSheet()
        }
        .onAppear {
            camera.setHighResolutionMode(wants48MPMode)
            camera.setFrontMirror(mirrorFrontCamera)
            camera.syncLens(currentLens)
            camera.syncPreview(settings: settings, cubes: library.resolve(settings))
            camera.start()
            prepareCapturePipeline()
            app.syncLockedCaptureContext()
        }
        .onDisappear {
            cancelCountdown()
        }
        .onChange(of: mirrorFrontCamera) { _, enabled in
            camera.setFrontMirror(enabled)
        }
        // 48 MP ProRAW: switch the back input to the physical main camera
        // (48 MP bucket, main-camera digital zoom); picking 12 / 24 MP, the
        // standard format or the front camera switches back to the
        // virtual multi-camera.
        .onChange(of: wants48MPMode) { _, want in
            camera.setHighResolutionMode(want)
            prepareCapturePipeline()
        }
        .onChange(of: rawBadgeActive) { _, _ in prepareCapturePipeline() }
        .onChange(of: effectiveRawMegapixels) { _, _ in prepareCapturePipeline() }
        .onChange(of: effectiveStandardMegapixels) { _, _ in prepareCapturePipeline() }
        // Belt and suspenders: AppModel already pushes every cameraSettings
        // change to PreviewFrameStore from its didSet, but also mirror the
        // change straight from the view so the viewfinder can never render a
        // stale look / strength (e.g. intensity slider moves).
        .onChange(of: app.cameraSettings) { _, newValue in
            camera.syncPreview(settings: newValue, cubes: library.resolve(newValue))
        }
        // Mirror capture format / film-edge preferences to the lock-screen
        // capture extension (it cannot read the app's UserDefaults).
        .onChange(of: lockedCapturePrefsSignature) { _, _ in
            app.syncLockedCaptureContext()
        }
        // Hardware shutter: a full press of the Camera Control button (and the
        // Action button / volume keys) exposes a photo exactly like tapping the
        // on-screen shutter. `onCameraCaptureEvent` needs iOS 18 and a running
        // capture session; on iOS 17 the helper is a no-op.
        .cameraControlCaptureEvent(isEnabled: camera.status == .running && app.tab == .camera) {
            captureFromCameraControl()
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                camera.cycleFlash()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: flashSymbol)
                        .font(.system(size: 12, weight: .semibold))
                    Text(L("闪光 ", "Flash ") + effectiveFlashSetting.label)
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .glassPill()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("闪光灯", "Flash")))

            Button {
                showPresets = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold))
                    Text(L("配方", "Formulas"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .glassPill()
            }
            .buttonStyle(.plain)

            // Capture format badge: shows the active format + resolution
            // ("ProRAW 48" / "ProRAW 12" / "标准 24"). Tapping opens the format
            // & resolution picker instead of blind-toggling.
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                    showFormatMenu.toggle()
                }
                Haptics.selection()
            } label: {
                HStack(spacing: 4) {
                    Text(rawBadgeTitle)
                        .font(.system(size: 12, weight: .bold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .opacity(0.75)
                }
                .foregroundStyle(badgeHighlighted ? Palette.onAccent : (camera.supportsProRAW ? Palette.textPrimary : Palette.textTertiary))
                .padding(.horizontal, 12)
                .frame(height: 34)
                .glassPill(
                    tint: badgeHighlighted ? Palette.amber : nil,
                    interactive: camera.status == .running,
                    fallbackFill: badgeHighlighted ? Palette.amber : Palette.raised,
                    fallbackStroke: !badgeHighlighted
                )
            }
            .buttonStyle(.plain)
            .disabled(camera.status != .running)
            .accessibilityLabel(Text(L("拍摄格式与分辨率，点击选择", "Capture format and resolution, tap to choose")))

            Spacer()

            IconButton(
                systemName: "square.grid.3x3",
                size: 14,
                active: showGrid,
                accessibilityLabel: L("构图网格", "Composition grid")
            ) {
                showGrid.toggle()
                Haptics.selection()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    // MARK: - Capture format

    /// Snapshot of every `@AppStorage` capture preference; any change pushes a
    /// fresh `CameraCaptureIntent` app context for the lock-screen extension.
    private var lockedCapturePrefsSignature: String {
        "\(preferProRAW)|\(rawMegapixelsChoice)|\(standardMegapixelsChoice)|\(outputFormatRaw)|\(keepOriginal)|\(filmEdgeEnabled)|\(filmEdgeGaugeRaw)|\(filmEdgeDate)|\(filmEdgeFrame)|\(mirrorFrontCamera)"
    }

    private var outputFormat: ExportFormat {
        ExportFormat(rawValue: outputFormatRaw) ?? .jpeg
    }

    /// Film renders default to JPEG at quality 1.0 ("无损画质"); HEIC uses 0.98.
    private var outputQuality: Double {
        outputFormat == .heic ? 0.98 : 1.0
    }

    private var rawBadgeActive: Bool {
        preferProRAW && camera.supportsProRAW
    }

    /// Badge is tinted amber while the special capture mode (ProRAW) is active.
    private var badgeHighlighted: Bool {
        rawBadgeActive
    }

    /// The flash mode the top bar shows and capture requests use.
    private var effectiveFlashSetting: CameraModel.FlashSetting {
        camera.flashSetting
    }

    /// Resolution the next ProRAW shot will use: the explicit choice when the
    /// panel offers it (active device buckets + the main camera's 48 MP bucket),
    /// else the active device's largest ProRAW bucket. 48 MP stays opt-in: the
    /// default (choice 0) never leaves the virtual multi-camera.
    private var effectiveRawMegapixels: Int {
        let options = camera.offeredRawOptions
        if rawMegapixelsChoice > 0, options.contains(where: { $0.megapixels == rawMegapixelsChoice }) {
            return rawMegapixelsChoice
        }
        return camera.rawResolutionOptions.last?.megapixels ?? camera.rawCaptureMegapixels
    }

    /// True while the selected resolution (ProRAW or standard) is 48 MP and
    /// the back camera is active: the viewfinder then uses the physical main
    /// camera (which exposes the 48 MP still bucket) instead of the virtual
    /// multi-camera, so zoom falls back to main-camera digital zoom.
    private var wants48MPMode: Bool {
        guard camera.cameraPosition == .back else { return false }
        guard camera.offeredRawOptions.contains(where: { $0.megapixels == 48 }) else { return false }
        let choice = rawBadgeActive ? rawMegapixelsChoice : standardMegapixelsChoice
        return choice == 48
    }

    /// Tells the photo output the shape of the next shot so high-resolution
    /// resources are preallocated before the shutter is pressed.
    private func prepareCapturePipeline() {
        camera.preparePhotoCapture(
            preferRAW: preferProRAW,
            targetMegapixels: rawBadgeActive ? effectiveRawMegapixels : effectiveStandardMegapixels
        )
    }

    /// Resolution the next standard (HEIC / JPEG) shot will use: the explicit
    /// choice when the panel offers it, else the active device's default
    /// (24 MP fused, never the opt-in 48 MP bucket).
    private var effectiveStandardMegapixels: Int {
        let options = camera.offeredStandardOptions
        if standardMegapixelsChoice > 0, options.contains(where: { $0.megapixels == standardMegapixelsChoice }) {
            return standardMegapixelsChoice
        }
        return camera.standardResolutionOptions.last?.megapixels ?? camera.standardCaptureMegapixels
    }

    private var rawBadgeTitle: String {
        if rawBadgeActive {
            // A flash-lit ProRAW frame is fused in the 12 MP path, so a forced
            // flash lowers the badge to the flash bucket (matching the system
            // Camera's "flash photos are always saved at 12 MP").
            let megapixels = camera.flashSetting == .on && camera.rawFlashCaptureMegapixels > 0
                ? camera.rawFlashCaptureMegapixels
                : effectiveRawMegapixels
            return megapixels > 0 ? "ProRAW \(megapixels)" : "ProRAW"
        }
        let megapixels = effectiveStandardMegapixels
        guard megapixels > 0 else { return L("标准", "Standard") }
        return L("标准 \(megapixels)", "\(megapixels) MP")
    }

    private var flashSymbol: String {
        switch effectiveFlashSetting {
        case .auto: return "bolt.badge.automatic.fill"
        case .on: return "bolt.fill"
        case .off: return "bolt.slash.fill"
        }
    }

    // MARK: - Format picker

    /// Popup anchored under the top bar: pick the capture format (ProRAW /
    /// standard) and the resolution (12 / 24 / 48 MP) for the active lens.
    private var formatMenuOverlay: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.16)) { showFormatMenu = false }
                }

            CaptureFormatPanel(
                preferRAW: $preferProRAW,
                rawMegapixelsChoice: $rawMegapixelsChoice,
                standardMegapixelsChoice: $standardMegapixelsChoice,
                filmEdgeEnabled: $filmEdgeEnabled,
                filmEdgeGaugeRaw: $filmEdgeGaugeRaw,
                filmEdgeDate: $filmEdgeDate,
                onClose: {
                    withAnimation(.easeOut(duration: 0.16)) { showFormatMenu = false }
                }
            )
            .padding(.horizontal, 16)
            .padding(.top, 46)
        }
        .transition(.opacity)
    }

    // MARK: - Viewfinder

    private var viewfinder: some View {
        GeometryReader { geo in
            let aspect = viewfinderAspect(settings)
            let fitted = fittedSize(aspect: aspect, in: geo.size)
            viewfinderContent(size: fitted)
                .frame(width: fitted.width, height: fitted.height)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .gesture(pinchGesture)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    private func viewfinderContent(size: CGSize) -> some View {
        ZStack {
            CameraPreviewView(store: camera.previewStore)

            // Tap-to-focus layer: sits directly above the preview so taps always
            // reach focus handling (UIKit touchesEnded inside an
            // UIViewRepresentable can be swallowed by SwiftUI gesture hosts).
            // The lens / zoom / grid / reticle layers are added later in the
            // ZStack, so buttons keep their own hit areas and decorative
            // overlays stay non-interactive.
            if camera.status == .running {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 1, coordinateSpace: .local) { location in
                        handleTap(at: location, in: size)
                    }
            }

            if showGrid && camera.status == .running {
                GridOverlay()
            }

            if let focusPoint {
                FocusReticle()
                    .position(focusPoint)
            }

            // Subject lock box: follows the native face / body / pet detection
            // the autofocus is currently locked onto (nil when none).
            FocusSubjectOverlay(readout: camera.focusReadout)

            // Self-timer countdown: big digits, same treatment as the lock screen.
            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 84, weight: .bold, design: .rounded))
                    .foregroundStyle(Palette.finderText)
                    .shadow(color: .black.opacity(0.55), radius: 16, y: 4)
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if camera.status == .running {
                lookBadgeOverlay
                bottomOverlay
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }

            statusOverlay
        }
    }

    private var lookBadgeOverlay: some View {
        VStack {
            HStack {
                if let id = settings.primaryLookID {
                    // Tapping the badge opens the strength sheet so the
                    // percentage is adjustable without leaving the camera.
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            showIntensity = true
                        }
                        Haptics.selection()
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Palette.amber)
                                .frame(width: 6, height: 6)
                            Text(lookBadgeText(for: id))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Palette.finderText)
                                .lineLimit(1)
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Palette.finderSecondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        // No Liquid Glass over the viewfinder: glass refracts
                        // the live preview at its edges. Opaque capsule instead.
                        .solidPill(fill: Palette.finderFill, stroke: Palette.finderStroke)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(L("调整风格强度", "Adjust look strength")))
                }
                // Vintage-lens chip: opens the lens picker. The lens is
                // orthogonal to the film look (optics vs colour).
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        showLensPicker = true
                    }
                    Haptics.selection()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "camera.aperture")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(currentLens == nil ? Palette.finderSecondary : Palette.amber)
                        Text(currentLens?.shortName ?? L("镜头", "Lens"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.finderText)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .solidPill(fill: Palette.finderFill, stroke: Palette.finderStroke)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("选择镜头", "Choose lens")))
                Spacer()
                if camera.isUsingFrontCamera {
                    Button {
                        mirrorFrontCamera.toggle()
                        camera.setFrontMirror(mirrorFrontCamera)
                        Haptics.selection()
                    } label: {
                        Image(systemName: "arrow.left.and.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(mirrorFrontCamera ? Palette.amber : Palette.finderText)
                            .frame(width: 32, height: 30)
                            .solidPill(fill: Palette.finderFill, stroke: Palette.finderStroke)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(L("前置镜头镜像", "Mirror front camera")))
                }
            }
            Spacer()
        }
        .padding(12)
    }

    /// Badge in the viewfinder: "Film · 37%", or "Film · 0%（原片）" when the
    /// strength is fully down, so a persisted 0 % is never mistaken for a
    /// broken film look.
    private func lookBadgeText(for id: String) -> String {
        let title = library.title(for: id)
        if settings.primaryIntensity <= 0.001 {
            return "\(title) · 0% \(L("（原片）", "(original)"))"
        }
        return "\(title) · \(Fmt.percent(settings.primaryIntensity))"
    }

    // MARK: - Look strength

    /// Strength sheet for the active look: slider, -/+ steps and quick
    /// percentages. Changes apply to the viewfinder live and persist with the
    /// camera settings.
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
                        Text(app.library.title(for: settings.primaryLookID))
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
                    intensityStepButton(systemName: "minus") {
                        app.adjustPrimaryIntensity(by: -0.1)
                    }
                    Slider(
                        value: Binding(
                            get: { app.cameraSettings.primaryIntensity },
                            set: { app.setPrimaryIntensity($0) }
                        ),
                        in: 0...1
                    )
                    .tint(Palette.amber)
                    intensityStepButton(systemName: "plus") {
                        app.adjustPrimaryIntensity(by: 0.1)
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

    // MARK: - Lens picker

    private var currentLens: LensProfile? {
        LensCatalog.profile(id: app.cameraLensID)
    }

    /// Lens picker card: optical profiles (standard + vintage) selected
    /// independently of the film look. The list is short; each row shows the
    /// lens character and the selected one is amber.
    private var lensPickerOverlay: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture { dismissLensPicker() }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Palette.amber)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("镜头", "Lens"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Palette.textPrimary)
                        Text(L("光学特性与胶片颜色独立选择", "Optics, independent of the film look"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Button {
                        dismissLensPicker()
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

                lensRow(
                    id: nil,
                    title: L("标准镜头", "Standard lens"),
                    subtitle: L("未添加额外光学效果（畸变 / 色散 / 边缘柔化 / 暗角 / 眩光均为零）",
                                "No added optics: zero distortion, fringing, edge softness, vignetting and glare")
                )
                ForEach(LensCatalog.all) { lens in
                    lensRow(
                        id: lens.id,
                        title: "\(lens.brand) · \(lens.name)",
                        subtitle: lens.tagline
                    )
                }

                Text(L("镜头模拟光线穿过老镜头的特性：八羽怪（蔡司 Biotar 58/2 仿制，f/2 全开）的焦外亮点与背景会沿圆周旋转拉伸成漩涡，越靠边越强、中心保持清晰；检测到人物时人物保持清晰、只有背景旋转。对着树叶缝隙光、串灯、夜景灯光等杂乱亮点背景时最明显。",
                       "Lenses model how light passes through old glass: the Helios 44-2 (a wide-open f/2 Biotar copy) smears out-of-focus highlights and background along circles into a rotating vortex, strongest toward the corners with the centre kept sharp; detected people are kept sharp while the background still spins — most visible against busy bright backgrounds such as dappled foliage, string lights or night lights."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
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

    private func lensRow(id: String?, title: String, subtitle: String) -> some View {
        let active = app.cameraLensID == id
        return Button {
            app.cameraLensID = id
            Haptics.selection()
            withAnimation(.easeOut(duration: 0.16)) { showLensPicker = false }
        } label: {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(active ? Palette.amber : Palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if active {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.amber)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(active ? Palette.amber.opacity(0.14) : Palette.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(active ? Palette.amber.opacity(0.65) : Palette.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func dismissLensPicker() {
        withAnimation(.easeOut(duration: 0.16)) { showLensPicker = false }
    }

    private func intensityChip(_ value: Double) -> some View {
        let active = abs(value - settings.primaryIntensity) < 0.005
        return Button {
            app.setPrimaryIntensity(value)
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

    private func intensityStepButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.textPrimary)
                .frame(width: 30, height: 30)
                .glassCircle()
                // Larger hit area than the drawn disc, so a slightly off tap
                // still registers.
                .frame(width: 38, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func dismissIntensity() {
        withAnimation(.easeOut(duration: 0.16)) { showIntensity = false }
    }

    private var bottomOverlay: some View {
        VStack(spacing: 8) {
            CameraZoomBar(camera: camera, readout: camera.zoomReadout)
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var statusOverlay: some View {
        switch camera.status {
        case .running, .idle:
            EmptyView()
        case .requestingPermission:
            statusCard(
                icon: "camera.fill",
                title: L("正在请求相机权限…", "Requesting camera access…"),
                message: nil,
                showsSettingsButton: false
            )
        case .unauthorized:
            statusCard(
                icon: "camera.fill",
                title: L("需要相机权限", "Camera access needed"),
                message: L("请在系统设置中允许 LumaFilm 使用相机来取景与拍摄。",
                           "Allow LumaFilm to use the camera in Settings to frame and capture photos."),
                showsSettingsButton: true
            )
        case .interrupted:
            statusCard(
                icon: "camera.fill",
                title: L("相机暂时不可用", "Camera temporarily unavailable"),
                message: L("可能被其他应用占用，回到 LumaFilm 后会自动恢复。",
                           "Another app may be using the camera. It resumes when LumaFilm is active again."),
                showsSettingsButton: false
            )
        case .unavailable(let message):
            statusCard(
                icon: "camera.fill",
                title: L("无法启动相机", "Camera unavailable"),
                message: message,
                showsSettingsButton: false
            )
        }
    }

    private func statusCard(icon: String, title: String, message: String?, showsSettingsButton: Bool) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(Palette.textTertiary)
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 26)
            }
            if showsSettingsButton {
                Button {
                    openSystemSettings()
                } label: {
                    Text(L("打开系统设置", "Open Settings"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Palette.amber))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface.opacity(0.94))
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 8) {
            exposureRow
            lookStrip
            shutterRow
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var exposureRow: some View {
        HStack(spacing: 10) {
            Text("EV")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Palette.textTertiary)

            Button {
                camera.setExposureBias(camera.exposureBias - 0.1)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: 28, height: 28)
                    .glassCircle()
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Slider(
                value: Binding(
                    get: { camera.exposureBias },
                    set: { camera.setExposureBias($0) }
                ),
                in: -2...2
            )
            .tint(Palette.amber)

            Button {
                camera.setExposureBias(camera.exposureBias + 0.1)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: 28, height: 28)
                    .glassCircle()
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text(Fmt.signed(camera.exposureBias, digits: 1))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(abs(camera.exposureBias) > 0.001 ? Palette.amber : Palette.textTertiary)
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 18)
    }

    private var lookStrip: some View {
        LookStripView()
    }

    /// Newest finished roll entry, shown in the shutter's bottom-left roll
    /// button (its preview is decoded from the archived original file).
    private var latestReadyRoll: CameraModel.RollItem? {
        camera.roll.first { $0.phase == .ready }
    }

    private var shutterRow: some View {
        HStack {
            Button {
                showRoll = true
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Palette.raised)
                    if let newest = latestReadyRoll {
                        RollPreviewImage(item: newest, maxPixel: 300, contentMode: .fill)
                    } else {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Palette.textTertiary)
                    }
                    // Development runs after the shutter is free again; show
                    // that a frame is still being developed here instead of
                    // locking the shutter.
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
            }
            .buttonStyle(.plain)
            .disabled(camera.roll.isEmpty)
            .accessibilityLabel(Text(L("查看拍摄记录", "View captures")))

            Spacer()

            Button {
                capture()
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
                            .tint(Palette.onAccent)
                    }
                }
                .scaleEffect(camera.isCapturing ? 0.94 : 1.0)
                .animation(.easeInOut(duration: 0.15), value: camera.isCapturing)
            }
            .buttonStyle(.plain)
            .disabled(camera.status != .running || camera.isCapturing)
            .opacity(camera.status == .running ? 1 : 0.4)
            .accessibilityLabel(Text(L("拍摄", "Take photo")))

            Spacer()

            HStack(spacing: 6) {
                // Self-timer: off → 3 s → 10 s → off (amber when armed).
                Button {
                    timerSeconds = timerSeconds == 0 ? 3 : (timerSeconds == 3 ? 10 : 0)
                    Haptics.selection()
                    if timerSeconds == 0 { cancelCountdown() }
                } label: {
                    ZStack {
                        Image(systemName: "timer")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(timerSeconds > 0 ? Palette.onAccent : Palette.textPrimary)
                        if timerSeconds > 0 {
                            Text("\(timerSeconds)")
                                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                .foregroundStyle(Palette.amber)
                                .padding(.horizontal, 3)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Palette.surface))
                                .offset(x: 12, y: 12)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .glassCircle(
                        tint: timerSeconds > 0 ? Palette.amber : nil,
                        fallbackFill: timerSeconds > 0 ? Palette.amber : Palette.raised,
                        fallbackStroke: timerSeconds == 0
                    )
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("定时拍照（关 / 3 秒 / 10 秒）", "Self-timer (off / 3s / 10s)")))

                IconButton(
                    systemName: "arrow.triangle.2.circlepath.camera",
                    size: 19,
                    accessibilityLabel: L("切换前后摄像头", "Flip camera")
                ) {
                    cancelCountdown()
                    camera.toggleCamera()
                }
                .frame(width: 50, height: 50)
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 2)
    }

    // MARK: - Actions

    /// Hardware-button shutter (Camera Control full press, Action button or
    /// volume keys). Mirrors the on-screen shutter button: ignored while the
    /// session is not running, while a frame is still being exposed, or while
    /// a sheet (roll / formulas) covers the viewfinder.
    private func captureFromCameraControl() {
        guard app.tab == .camera, camera.status == .running, !camera.isCapturing,
              !showRoll, !showPresets else { return }
        capture()
    }

    /// Entry point for the on-screen shutter and the hardware capture buttons.
    /// A second press while a countdown is running cancels it; otherwise the
    /// self-timer (when armed) delays the actual capture.
    private func capture() {
        if countdownTask != nil {
            cancelCountdown()
            return
        }
        guard camera.status == .running, !camera.isCapturing else { return }
        if timerSeconds > 0 {
            startCountdown()
        } else {
            fireCapture()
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
            fireCapture()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    /// Performs the capture with the current look / format / film-edge prefs.
    private func fireCapture() {
        guard camera.status == .running, !camera.isCapturing else { return }
        let activeSettings = app.cameraSettings
        var shotSettings = activeSettings
        if camera.isUsingFrontCamera && mirrorFrontCamera {
            // 所见即所得: the mirrored front preview is saved mirrored too.
            shotSettings.flipHorizontal.toggle()
        }
        let request = CaptureRequest(
            settings: shotSettings,
            cubes: library.resolve(shotSettings),
            outputFormat: outputFormat,
            outputQuality: outputQuality,
            preferRAW: preferProRAW,
            targetMegapixels: rawBadgeActive ? effectiveRawMegapixels : effectiveStandardMegapixels,
            keepOriginal: keepOriginal,
            filmEdge: currentFilmEdge,
            lens: currentLens
        )
        if filmEdgeEnabled {
            filmEdgeFrame = filmEdgeFrame >= 36 ? 1 : filmEdgeFrame + 1
        }
        camera.capturePhoto(request)
    }

    // MARK: - Film edge request

    private static let filmEdgeDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yy MM dd"
        return formatter
    }()

    /// Brand word for the strip edge: the active look's brand in capitals
    /// ("Kodak" → "KODAK", "Fujifilm" → "FUJIFILM"). Empty for plain "原片".
    private var filmEdgeBrand: String {
        guard let id = settings.primaryLookID, let look = library.look(for: id) else { return "" }
        return look.brand.uppercased()
    }

    /// Stock name for the strip edge: the active look's name in capitals
    /// ("Portra 400" → "PORTRA 400"); plain "原片" falls back to LUMAFILM 400.
    private var filmEdgeImprint: String {
        if let id = settings.primaryLookID, let look = library.look(for: id) {
            let name = look.name.uppercased()
            if !name.isEmpty { return name }
        }
        return "LUMAFILM 400"
    }

    private var currentFilmEdge: FilmEdgeSettings? {
        guard filmEdgeEnabled else { return nil }
        var edge = FilmEdgeSettings()
        edge.enabled = true
        edge.gauge = FilmEdgeSettings.Gauge(rawValue: filmEdgeGaugeRaw) ?? .film135
        edge.edgeBrand = filmEdgeBrand
        edge.edgeText = filmEdgeImprint
        edge.showFrameNumber = true
        edge.frameNumber = filmEdgeFrame
        edge.showDate = filmEdgeDate
        edge.dateText = Self.filmEdgeDateFormatter.string(from: Date())
        return edge
    }

    private func handleTap(at point: CGPoint, in size: CGSize) {
        guard camera.status == .running, size.width > 0, size.height > 0 else { return }
        let u = min(max(point.x / size.width, 0), 1)
        let v = min(max(point.y / size.height, 0), 1)
        // Portrait preview (u right, v down) → the camera maps it to sensor
        // coordinates (including the front-camera mirror).
        camera.focus(atPreviewUnit: CGPoint(x: u, y: v))
        Haptics.selection()

        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
            focusPoint = point
        }
        focusHideTask?.cancel()
        focusHideTask = Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                focusPoint = nil
            }
        }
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

    /// Width / height of the frame the shutter will actually capture, taking
    /// rotation and the chosen crop ratio into account.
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

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// Isolates the zoom ruler from the rest of the camera screen: only this view
/// observes the high-frequency `zoomReadout`, so pinching or scrubbing
/// re-renders a few pills and the readout instead of the viewfinder wrapper,
/// film strip and top bar on every gesture event.
private struct CameraZoomBar: View {
    let camera: CameraModel
    @ObservedObject var readout: CameraModel.ZoomReadout

    var body: some View {
        ZoomControl(
            stops: readout.stops,
            zoom: readout.factor,
            onSelect: { stop in
                camera.setZoom(stop, snapLens: true)
                Haptics.selection()
            },
            onScrub: { value in
                camera.setZoom(value)
            }
        )
    }
}

// MARK: - Capture format & resolution picker

/// Popup card shown under the top bar when tapping the format badge: choose
/// ProRAW or standard capture, then pick a resolution (12 / 24 / 48 MP).
/// Options the active lens or format can't deliver stay visible but dimmed so
/// it's clear why 48 MP is ProRAW-only or 24 MP is standard-only.
private struct CaptureFormatPanel: View {
    @EnvironmentObject private var app: AppModel
    @Binding var preferRAW: Bool
    @Binding var rawMegapixelsChoice: Int
    @Binding var standardMegapixelsChoice: Int
    @Binding var filmEdgeEnabled: Bool
    @Binding var filmEdgeGaugeRaw: String
    @Binding var filmEdgeDate: Bool
    let onClose: () -> Void

    private var camera: CameraModel { app.camera }

    /// ProRAW is only selectable on a lens that can actually shoot it.
    private var canShootRAW: Bool { camera.supportsProRAW }
    private var shootingRAW: Bool { preferRAW && canShootRAW }

    private var activeOptions: [CaptureResolution] {
        shootingRAW ? camera.offeredRawOptions : camera.offeredStandardOptions
    }

    private var choice: Int {
        shootingRAW ? rawMegapixelsChoice : standardMegapixelsChoice
    }

    private var effectiveMegapixels: Int {
        if choice > 0, activeOptions.contains(where: { $0.megapixels == choice }) { return choice }
        // Default = the active device's own default bucket (24 MP on a Pro
        // multi-camera), NOT the opt-in 48 MP bucket appended for the panel —
        // otherwise the 48 MP chip would look selected while the capture
        // request still defaults to 24 MP and tapping it would do nothing.
        let defaults = shootingRAW ? camera.rawResolutionOptions : camera.standardResolutionOptions
        return defaults.last?.megapixels ?? 0
    }

    /// Forced flash on ProRAW always lands on the 12 MP bucket.
    private var flashForcedTwelve: Bool {
        shootingRAW && camera.flashSetting == .on && camera.rawFlashCaptureMegapixels > 0
    }

    private var summary: String {
        let format = shootingRAW ? "ProRAW" : L("标准", "Standard")
        if flashForcedTwelve {
            return L("\(format) · \(camera.rawFlashCaptureMegapixels) MP · 闪光固定",
                     "\(format) · \(camera.rawFlashCaptureMegapixels) MP · flash locked")
        }
        if let option = activeOptions.first(where: { $0.megapixels == effectiveMegapixels }) {
            return "\(format) · \(option.megapixels) MP · \(option.dimensionText)"
        }
        return format
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            formatSection
            resolutionSection
            filmEdgeSection
        }
        .padding(16)
        // Liquid Glass card on iOS 26+, the original opaque rounded card before.
        .glassRoundedRect(
            cornerRadius: 24,
            fallbackFill: Palette.surface,
            fallbackStrokeColor: Palette.hairlineStrong
        )
        .shadow(color: .black.opacity(0.5), radius: 26, x: 0, y: 12)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("拍摄格式", "Capture Format"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.textPrimary)
                Text(summary)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: 30, height: 30)
                    .glassCircle()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("关闭", "Close")))
        }
    }

    // MARK: Format

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel(L("格式", "Format"))
            HStack(spacing: 8) {
                formatChip(
                    title: "ProRAW",
                    caption: "DNG",
                    selected: shootingRAW,
                    enabled: canShootRAW
                ) {
                    preferRAW = true
                }
                formatChip(
                    title: L("标准", "Standard"),
                    caption: "HEIC / JPEG",
                    selected: !shootingRAW,
                    enabled: true
                ) {
                    preferRAW = false
                }
            }
            if !canShootRAW {
                Text(L("当前镜头不支持 ProRAW，只能拍标准格式。",
                       "This lens can't shoot ProRAW; standard capture only."))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textTertiary)
            }
        }
    }

    // MARK: Film edge

    private var filmEdgeGauge: FilmEdgeSettings.Gauge {
        FilmEdgeSettings.Gauge(rawValue: filmEdgeGaugeRaw) ?? .film135
    }

    private var filmEdgeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel(L("片边", "Film edge"))
            Button {
                filmEdgeEnabled.toggle()
                Haptics.selection()
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("胶片片边", "Film Edge"))
                            .font(.system(size: 13, weight: .bold))
                        Text(filmEdgeEnabled
                             ? L("\(filmEdgeGauge.title) · 黑底片基 / 橙色边字 / 帧号",
                                 "\(filmEdgeGauge.title) · black base, orange edge print, frame no.")
                             : L("关闭 · 成片不带片边", "Off · plain film render"))
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .opacity(0.8)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(filmEdgeEnabled ? Palette.onAccent : Palette.textPrimary)
                    Spacer(minLength: 8)
                    Text(filmEdgeEnabled ? L("已开启", "ON") : L("关闭", "OFF"))
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(filmEdgeEnabled ? Palette.onAccent : Palette.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(filmEdgeEnabled ? Palette.onAccent.opacity(0.18) : Palette.raised)
                        )
                }
                .padding(.horizontal, 12)
                .frame(height: 48)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassRoundedRect(
                    cornerRadius: 14,
                    tint: filmEdgeEnabled ? Palette.amber : nil,
                    interactive: true,
                    fallbackFill: filmEdgeEnabled ? Palette.amber : Palette.raised,
                    fallbackStrokeColor: filmEdgeEnabled ? Color.clear : Palette.hairline
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("胶片片边", "Film Edge")))
            .accessibilityValue(Text(filmEdgeEnabled ? L("已开启", "On") : L("关闭", "Off")))

            if filmEdgeEnabled {
                HStack(spacing: 8) {
                    ForEach(FilmEdgeSettings.Gauge.allCases) { gauge in
                        PillButton(title: gauge.title, isSelected: filmEdgeGauge == gauge, compact: true) {
                            filmEdgeGaugeRaw = gauge.rawValue
                            Haptics.selection()
                        }
                    }
                    PillButton(title: L("日期戳", "Date back"), isSelected: filmEdgeDate, compact: true) {
                        filmEdgeDate.toggle()
                        Haptics.selection()
                    }
                }
                Text(filmEdgeHint)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var filmEdgeHint: String {
        L("成片按画幅居中裁切（135 = 3:2、120 6×7 = 5:4），套上黑底片基、橙色边字（品牌 + 胶片名）、当前帧号与下一帧号、左侧起始标记；原片 / DNG 不受影响。片边版式为风格化复原。",
          "The film render is centre-cropped to the frame (135 = 3:2, 120 6×7 = 5:4) and laid on a black strip with orange edge print (brand + stock name), the current and next frame numbers and left-side start markers. Originals / DNG stay untouched. The edge layout is a stylised recreation.")
    }

    private func formatChip(
        title: String,
        caption: String,
        selected: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            guard enabled, !selected else { return }
            action()
            Haptics.selection()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                Text(caption)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .opacity(0.8)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(chipForeground(selected: selected, enabled: enabled))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .frame(height: 48)
            .glassRoundedRect(
                cornerRadius: 14,
                tint: selected ? Palette.amber : nil,
                interactive: enabled,
                fallbackFill: chipFill(selected: selected, enabled: enabled),
                fallbackStrokeColor: chipStroke(selected: selected, enabled: enabled)
            )
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: Resolution

    private static let allMegapixels = [12, 24, 48]

    private var resolutionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel(L("分辨率", "Resolution"))
            HStack(spacing: 8) {
                ForEach(Self.allMegapixels, id: \.self) { megapixels in
                    resolutionChip(megapixels)
                }
            }
            Text(resolutionHint)
                .font(.system(size: 11))
                .foregroundStyle(Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func resolutionChip(_ megapixels: Int) -> some View {
        let option = activeOptions.first(where: { $0.megapixels == megapixels })
        let enabled = option != nil
        let selected = enabled && effectiveMegapixels == megapixels
        let caption: String
        if let option = option {
            caption = option.dimensionText
        } else {
            caption = unavailableCaption(for: megapixels)
        }
        return Button {
            guard let option, !selected else { return }
            if shootingRAW {
                rawMegapixelsChoice = option.megapixels
            } else {
                standardMegapixelsChoice = option.megapixels
            }
            Haptics.selection()
        } label: {
            VStack(spacing: 3) {
                Text("\(megapixels) MP")
                    .font(.system(size: 13, weight: .bold))
                Text(caption)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(chipForeground(selected: selected, enabled: enabled))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .glassRoundedRect(
                cornerRadius: 14,
                tint: selected ? Palette.amber : nil,
                interactive: enabled,
                fallbackFill: chipFill(selected: selected, enabled: enabled),
                fallbackStrokeColor: chipStroke(selected: selected, enabled: enabled)
            )
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text("\(megapixels) MP"))
    }

    private func unavailableCaption(for megapixels: Int) -> String {
        if megapixels == 24, shootingRAW { return L("仅标准", "Standard only") }
        return L("不支持", "Not supported")
    }

    private var resolutionHint: String {
        if flashForcedTwelve {
            return L("闪光为「开启」：ProRAW 固定以 12 MP 拍摄，关闭闪光后才会输出 48 MP。",
                     "Flash is On: ProRAW is captured at 12 MP; turn flash off for 48 MP.")
        }
        let megapixels = effectiveMegapixels
        if shootingRAW {
            switch megapixels {
            case 48:
                return L("4800 万像素全分辨率（最高档）：细节最多、可大幅裁切；文件约 75 MB，仅在不闪光时输出。选中 48 MP 会切到物理主摄（变焦变成主摄数码变焦），选回 12 / 24 / 48 以外的档位即恢复虚拟多摄无缝变焦。",
                         "Full 48 MP: most detail and crop headroom, ~75 MB DNG, only without flash. 48 MP switches to the physical main camera (main-camera digital zoom); picking any other resolution returns to the virtual multi-camera's seamless zoom.")
            case 12:
                return L("1200 万像素像素合并输出：暗光更稳、文件约 25 MB。",
                         "12 MP pixel-binned output: steadier in low light, ~25 MB DNG.")
            default:
                return ""
            }
        } else {
            switch megapixels {
            case 48:
                return L("4800 万像素 HEIC / JPEG 直出：细节最多、文件较大；选中 48 MP 会切到物理主摄（变焦变成主摄数码变焦），选回 12 / 24 MP 即恢复虚拟多摄无缝变焦。",
                         "Full 48 MP HEIC / JPEG: most detail, larger files. 48 MP switches to the physical main camera (main-camera digital zoom); pick 12 / 24 MP to return to the virtual multi-camera's seamless zoom.")
            case 24:
                return L("2400 万像素多帧融合直出：细节与文件体积均衡，推荐默认。",
                         "24 MP fused output: balanced detail and file size, recommended.")
            case 12:
                return L("1200 万像素直出：文件更小、写入更快，适合连拍与分享。",
                         "12 MP output: smaller files and faster saves for bursts and sharing.")
            default:
                return ""
            }
        }
    }

    // MARK: Chip styling

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.textSecondary)
    }

    private func chipForeground(selected: Bool, enabled: Bool) -> Color {
        if selected { return Palette.onAccent }
        return enabled ? Palette.textPrimary : Palette.textTertiary
    }

    private func chipFill(selected: Bool, enabled: Bool) -> Color {
        if selected { return Palette.amber }
        return enabled ? Palette.raised : Palette.raised.opacity(0.4)
    }

    private func chipStroke(selected: Bool, enabled: Bool) -> Color {
        if selected { return Color.clear }
        return enabled ? Palette.hairline : Palette.hairline.opacity(0.6)
    }
}

// MARK: - Film strip

/// Horizontal film strip under the viewfinder. Each chip shows that look's
/// static colour swatch (six colours sampled through the LUT), matching the
/// film cards elsewhere in the app. There are deliberately no live viewfinder
/// thumbnails: rendering every visible look from the camera frame on a timer
/// competed with the viewfinder for GPU time and, with the film cube's lifted
/// toe, rendered as near-black tiles.
struct LookStripView: View {
    @EnvironmentObject private var app: AppModel

    private var settings: LookSettings { app.cameraSettings }
    private var library: LUTLibrary { app.library }

    /// Favourites first, then the rest, so pinned looks stay at the front.
    private var orderedIDs: [String] {
        let all = library.allLookIDs
        let favorites = all.filter { library.isFavorite($0) }
        let rest = all.filter { !library.isFavorite($0) }
        return favorites + rest
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    LookStripChip(
                        title: L("原片", "Original"),
                        isSelected: settings.primaryLookID == nil
                    ) {
                        app.chooseLookForCamera(nil)
                        Haptics.selection()
                    }
                    .id("strip-none")

                    ForEach(orderedIDs, id: \.self) { id in
                        LookStripChip(
                            title: chipTitle(for: id),
                            isSelected: settings.primaryLookID == id
                        ) {
                            app.chooseLookForCamera(id)
                            Haptics.selection()
                        }
                        .id("strip-\(id)")
                    }
                }
                .padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
            }
            // Pin the strip height: an unconstrained horizontal ScrollView is
            // greedy in a VStack and steals the space the viewfinder needs.
            .frame(height: 40)
            .clipped()
            .onAppear {
                if let id = settings.primaryLookID {
                    proxy.scrollTo("strip-\(id)", anchor: .center)
                }
            }
        }
    }

    private func chipTitle(for id: String) -> String {
        if let look = library.look(for: id) { return look.name }
        if let lut = library.userLUT(for: id) { return lut.name }
        return id
    }
}

struct LookStripChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    /// Text-only chip (no colour swatch / icon) in the controls column, so it
    /// gets the Liquid Glass capsule like the other controls: selected = amber
    /// tinted glass with dark text, the rest = regular glass with light text.
    var body: some View {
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
}

// MARK: - Capture roll sheet

/// In-app roll opened from the shutter's bottom-left thumbnail: every shot's
/// film render in a two-column grid, newest first. Entries still developing
/// show a "正在冲洗" placeholder and turn into their render when finished.
/// Untouched originals are never listed here — they live in the system Photos
/// library only.
struct CaptureRollSheet: View {
    @ObservedObject var camera: CameraModel
    @Environment(\.dismiss) private var dismiss
    @State private var detail: CameraModel.RollItem?

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("拍摄记录", "Captures"))
                            .font(.system(size: 22, weight: .bold, design: .serif))
                            .foregroundStyle(Palette.textPrimary)
                        Text(L("冲洗完成的胶片成片，点开可双指放大查看原图；未修原片请到系统相册查看",
                               "Developed film renders — tap to zoom the original; untouched originals are in the Photos app"))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Palette.textPrimary)
                            .frame(width: 36, height: 36)
                            .glassCircle()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(L("关闭", "Close")))
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)

                if camera.roll.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.stack")
                            .font(.system(size: 28))
                            .foregroundStyle(Palette.textTertiary)
                        Text(L("还没有拍过的照片", "No captures yet"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.textPrimary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(camera.roll) { item in
                                Button {
                                    detail = item
                                } label: {
                                    RollCell(item: item)
                                }
                                .buttonStyle(.plain)
                                .disabled(item.phase != .ready)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 24)
                    }
                }
            }
        }
        .sheet(item: $detail) { item in
            CaptureReviewSheet(item: item)
        }
        .presentationDetents([.large])
        .presentationBackground(Palette.ink)
        .onAppear {
            // The Photos library is the source of truth: drop entries whose
            // photo was deleted there since the roll was last opened.
            camera.pruneDeletedRollAssets()
        }
    }
}

/// One cell of the two-column roll grid: the finished film render (decoded
/// from the archived full-resolution original), or a "正在冲洗" /
/// "冲洗失败" placeholder for an unfinished entry.
private struct RollCell: View {
    let item: CameraModel.RollItem

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Palette.raised)
            switch item.phase {
            case .ready:
                if item.assetIdentifier != nil || item.reviewURL != nil || item.reviewImage != nil || item.thumbnail != nil {
                    // Display-sized image read straight from the Photos asset
                    // (the film render saved there), never a separate low-res
                    // thumbnail. The whole frame is shown, uncropped.
                    RollPreviewImage(item: item, maxPixel: 1000)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 22))
                        .foregroundStyle(Palette.textTertiary)
                }
            case .developing:
                VStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(Palette.amber)
                    Text(L("正在冲洗", "Developing"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                }
            case .failed:
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Palette.textTertiary)
                    Text(L("冲洗失败", "Failed"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Shows a roll image read from the Photos library asset saved at capture
/// time (film render, full resolution, edge included). Grid tiles and the
/// shutter preview both use it; ImageIO is only used for legacy sandbox-file
/// entries from builds ≤ v1.0.30. Network access stays off, so with iCloud
/// Optimize Storage whatever copy is stored locally is what gets shown.
private struct RollPreviewImage: View {
    let item: CameraModel.RollItem
    let maxPixel: CGFloat
    var contentMode: ContentMode = .fit
    @State private var loaded: UIImage?
    @State private var loadedKey: String?

    private var previewKey: String {
        if let id = item.assetIdentifier { return "asset#\(id)#\(Int(maxPixel))" }
        if let url = item.reviewURL { return "file#\(url.lastPathComponent)#\(Int(maxPixel))" }
        return "memory#\(item.id.uuidString)"
    }

    var body: some View {
        Group {
            if let image = (loadedKey == previewKey ? loaded : nil) ?? item.reviewImage ?? item.thumbnail {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.clear
            }
        }
        .task(id: previewKey) {
            let key = previewKey
            var image: UIImage?
            if let assetID = item.assetIdentifier {
                image = await RollArchive.requestImage(
                    assetID: assetID,
                    targetSize: CGSize(width: maxPixel, height: maxPixel)
                )
            } else if let url = item.reviewURL {
                image = await Task.detached(priority: .userInitiated) {
                    RollArchive.previewImage(for: url, maxPixel: maxPixel)
                }.value
            }
            guard !Task.isCancelled else { return }
            loaded = image
            loadedKey = key
        }
    }
}

// MARK: - Capture review sheet

struct CaptureReviewSheet: View {
    let item: CameraModel.RollItem
    @Environment(\.dismiss) private var dismiss
    @State private var share: SharePayload?
    /// Image read from the Photos asset (fast display-sized request first,
    /// then the full-size original). `item.reviewImage` is the rare in-memory
    /// fallback when Photos returned no placeholder.
    @State private var image: UIImage?
    @State private var isLoading = true

    private var displayImage: UIImage? { image ?? item.reviewImage ?? item.thumbnail }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            VStack(spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("成片", "Film render"))
                            .font(.system(size: 22, weight: .bold, design: .serif))
                            .foregroundStyle(Palette.textPrimary)
                        Text(reviewSubtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Palette.textPrimary)
                            .frame(width: 36, height: 36)
                            .glassCircle()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(L("关闭", "Close")))
                }

                if let displayImage {
                    // The film render from the Photos library: pinch / double-tap
                    // to zoom (1× fit up to 6×), pan when zoomed.
                    ZoomableImageView(image: displayImage)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .topTrailing) {
                            if isLoading {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .tint(Palette.finderText)
                                    .scaleEffect(0.8)
                                    .padding(9)
                                    .background(Circle().fill(Palette.finderFill))
                                    .padding(10)
                            }
                        }
                } else {
                    VStack(spacing: 10) {
                        if isLoading {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(Palette.amber)
                            Text(L("正在读取相册中的成片…", "Loading the film render from Photos…"))
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.textSecondary)
                        } else {
                            Image(systemName: "photo.badge.exclamationmark")
                                .font(.system(size: 26))
                                .foregroundStyle(Palette.textTertiary)
                            Text(L("相册里找不到这张成片了", "This photo is no longer in Photos"))
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                Button {
                    if let displayImage {
                        share = SharePayload(items: [displayImage])
                    }
                } label: {
                    Label(L("分享成片", "Share"), systemImage: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Capsule().fill(Palette.amber))
                }
                .buttonStyle(.plain)
                .disabled(displayImage == nil)
                .opacity(displayImage == nil ? 0.5 : 1)
            }
            .padding(20)
        }
        .presentationDetents([.large])
        .presentationBackground(Palette.ink)
        .sheet(item: $share) { payload in
            ActivityView(items: payload.items)
        }
        .task(id: item.id) {
            await loadImage()
        }
    }

    /// Reads the film render from the Photos asset: a display-sized request
    /// first (shows up immediately), then the full-size original. Network
    /// access is disabled — with iCloud Optimize Storage the locally available
    /// copy is what gets shown. Legacy sandbox entries decode their file.
    @MainActor
    private func loadImage() async {
        isLoading = true
        defer { isLoading = false }
        if let assetID = item.assetIdentifier {
            let preview = await RollArchive.requestImage(
                assetID: assetID,
                targetSize: CGSize(width: 1600, height: 1600)
            )
            guard !Task.isCancelled else { return }
            if let preview { image = preview }
            if let full = await RollArchive.requestFullImage(assetID: assetID), !Task.isCancelled {
                image = full
            }
        } else if let url = item.reviewURL {
            let loaded = await Task.detached(priority: .userInitiated) {
                RollArchive.fullImage(for: url)
            }.value
            guard !Task.isCancelled else { return }
            if let loaded { image = loaded }
        }
    }

    private var reviewSubtitle: String {
        switch (item.usedRAW, item.savedOriginal) {
        case (true, true):
            return L("ProRAW DNG 已冲洗：胶片成片 + 原始 DNG 均已保存到相册",
                     "ProRAW DNG developed: film render + original DNG saved to Photos")
        case (true, false):
            return L("ProRAW DNG 已冲洗为胶片成片并保存到相册",
                     "ProRAW DNG developed and saved to Photos as a film render")
        case (false, true):
            return L("已保存到相册：胶片成片 + 原始照片", "Saved to Photos: film render + original")
        case (false, false):
            return L("胶片成片已保存到相册", "Film render saved to Photos")
        }
    }
}

// MARK: - Zoomable image viewer

/// Pinch-zoomable / pannable viewer for the full-resolution film render.
/// Fits the image at 1×, zooms up to 6× the fit scale, pans when zoomed and
/// toggles fit ↔ 2.5× on double tap.
private struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView()
        view.setImage(image)
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.setImage(image)
    }
}

private final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    /// Untransformed pixel size of the current image (UIScrollView changes
    /// `imageView.frame` while zooming, so the frame can't be used for fit).
    private var imageSize: CGSize = .zero
    private var hasFitted = false
    private var fittedBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        bouncesZoom = true
        decelerationRate = .fast
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        imageView.addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setImage(_ image: UIImage) {
        guard imageView.image !== image else { return }
        imageView.image = image
        let size = image.size.width > 0 && image.size.height > 0 ? image.size : CGSize(width: 1, height: 1)
        imageSize = size
        imageView.transform = .identity
        imageView.frame = CGRect(origin: .zero, size: size)
        contentSize = size
        zoomScale = 1
        hasFitted = false
        fittedBoundsSize = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard imageView.image != nil, bounds.width > 0, bounds.height > 0,
              imageSize.width > 0, imageSize.height > 0 else { return }
        let fit = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        minimumZoomScale = fit
        maximumZoomScale = max(fit * 6, 1.0)
        if !hasFitted || fittedBoundsSize != bounds.size {
            // First layout for this image (or the view was resized): start at
            // the fit scale so the whole frame is visible, never at 1:1 pixels.
            hasFitted = true
            fittedBoundsSize = bounds.size
            if abs(zoomScale - fit) > 0.0001 { zoomScale = fit }
        } else if zoomScale < fit - 0.001 {
            zoomScale = fit
        }
        centerContent()
    }

    private func centerContent() {
        let scaledW = imageSize.width * zoomScale
        let scaledH = imageSize.height * zoomScale
        let dx = max((bounds.width - scaledW) / 2, 0)
        let dy = max((bounds.height - scaledH) / 2, 0)
        let inset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
        if contentInset != inset { contentInset = inset }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale + 0.01 {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let target = min(maximumZoomScale, minimumZoomScale * 2.5)
            let point = gesture.location(in: imageView)
            let size = CGSize(width: bounds.width / target, height: bounds.height / target)
            zoom(to: CGRect(
                x: point.x - size.width / 2,
                y: point.y - size.height / 2,
                width: size.width,
                height: size.height
            ), animated: true)
        }
    }
}

// MARK: - Formula picker for the viewfinder

struct CameraPresetSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    ScreenTitle(
                        title: L("取景配方", "Viewfinder Formulas"),
                        subtitle: L("一键套用暗房里保存的配方", "Apply a formula saved in the darkroom")
                    )
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Palette.textPrimary)
                            .frame(width: 36, height: 36)
                            .glassCircle()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(L("关闭", "Close")))
                }

                if app.presets.presets.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 28))
                            .foregroundStyle(Palette.textTertiary)
                        Text(L("还没有保存的配方", "No saved formulas yet"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.textPrimary)
                        Text(L("在「暗房」里调好一张照片后点击「存为配方」，就能在这里直接用于取景拍摄。",
                               "Tune a photo in the Darkroom and tap “Save Formula” to use it here while shooting."))
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(app.presets.presets) { preset in
                                Button {
                                    app.applyPresetToCamera(preset)
                                    Haptics.selection()
                                    dismiss()
                                } label: {
                                    presetRow(preset)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.bottom, 12)
                    }
                }
            }
            .padding(20)
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Palette.ink)
    }

    private func presetRow(_ preset: LookPreset) -> some View {
        let s = preset.settings
        var parts: [String] = [app.library.title(for: s.primaryLookID)]
        if s.grain > 0.01 { parts.append(L("颗粒 \(Fmt.percent(s.grain))", "Grain \(Fmt.percent(s.grain))")) }
        if s.halation > 0.01 { parts.append(L("光晕 \(Fmt.percent(s.halation))", "Halation \(Fmt.percent(s.halation))")) }
        if s.monochrome { parts.append(L("黑白", "B&W")) }
        return HStack(spacing: 12) {
            LookSwatch(colors: swatch(for: s), cornerRadius: 11)
                .frame(width: 46, height: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(preset.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(parts.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "arrow.up.right.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(Palette.amber)
        }
        .padding(12)
        .cardBackground(cornerRadius: 16)
    }

    private func swatch(for settings: LookSettings) -> [Color] {
        guard let id = settings.primaryLookID else { return LookSwatch.originalColors }
        return app.library.swatchColors(for: id)
    }
}

// MARK: - Hardware capture events (Camera Control / Action button / volume keys)

/// Registers the hardware capture handler when the running OS supports it.
///
/// `onCameraCaptureEvent` is iOS 18+, while LumaFilm still builds for iOS 17;
/// the modifier is a no-op on older systems. The system only delivers events
/// while the app is active with a running capture session, and turns the
/// button back to its default behaviour whenever `isEnabled` is false.
private extension View {
    @MainActor @ViewBuilder
    func cameraControlCaptureEvent(isEnabled: Bool, onShutter: @escaping () -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self.onCameraCaptureEvent(isEnabled: isEnabled) { event in
                // Fire on release ("press up"), the phase Apple recommends
                // for initiating capture; `.began` / `.cancelled` do nothing.
                guard event.phase == .ended else { return }
                onShutter()
            }
        } else {
            self
        }
    }
}
