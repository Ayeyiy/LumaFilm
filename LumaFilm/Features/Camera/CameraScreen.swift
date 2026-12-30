import SwiftUI
import UIKit

/// The viewfinder: live LUT preview, lens switcher, exposure compensation,
/// film strip and shutter. Portrait-only, matching the locked capture connections.
struct CameraScreen: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage("camera.showGrid") private var showGrid = true
    /// Default on: shoot Apple ProRAW DNG wherever the active lens supports it.
    @AppStorage("capture.preferProRAW") private var preferProRAW = true
    /// Film-render format for saved captures. Default is JPEG at quality 1.0.
    @AppStorage("capture.outputFormat") private var outputFormatRaw = ExportFormat.jpeg.rawValue
    /// Default on: the untouched ProRAW DNG (or standard capture) is saved next
    /// to the film render so every shot keeps its lossless negative.
    @AppStorage("capture.keepOriginal") private var keepOriginal = true

    @State private var focusPoint: CGPoint?
    @State private var focusHideTask: Task<Void, Never>?
    @State private var pinchStartZoom: Double?
    @State private var reviewItem: CameraModel.CapturedReview?
    @State private var showPresets = false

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
        }
        .sheet(item: $reviewItem) { item in
            CaptureReviewSheet(capture: item)
        }
        .sheet(isPresented: $showPresets) {
            CameraPresetSheet()
        }
        .onAppear {
            camera.syncPreview(settings: settings, cubes: library.resolve(settings))
            camera.start()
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
                .foregroundStyle(rawBadgeActive ? Palette.textTertiary : Palette.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .glassPill(interactive: !rawBadgeActive)
            }
            .buttonStyle(.plain)
            .disabled(rawBadgeActive)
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

            // Capture format badge: amber "ProRAW" when a ProRAW DNG will be shot,
            // dim "标准" when the active lens has no ProRAW (unsupported device / lens).
            Button {
                preferProRAW.toggle()
                Haptics.selection()
            } label: {
                Text(rawBadgeTitle)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(rawBadgeActive ? Palette.ink : (camera.supportsProRAW ? Palette.textPrimary : Palette.textTertiary))
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .glassPill(
                        tint: rawBadgeActive ? Palette.amber : nil,
                        interactive: camera.supportsProRAW && camera.status == .running,
                        fallbackFill: rawBadgeActive ? Palette.amber : Palette.raised,
                        fallbackStroke: !rawBadgeActive
                    )
            }
            .buttonStyle(.plain)
            .disabled(!camera.supportsProRAW || camera.status != .running)
            .accessibilityLabel(Text(L("拍摄格式：ProRAW 或标准", "Capture format: ProRAW or standard")))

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

    private var rawBadgeTitle: String {
        if rawBadgeActive {
            return camera.rawCaptureMegapixels > 0
                ? "ProRAW \(camera.rawCaptureMegapixels)"
                : "ProRAW"
        }
        guard camera.standardCaptureMegapixels > 0 else { return L("标准", "Standard") }
        return L("标准 \(camera.standardCaptureMegapixels)", "\(camera.standardCaptureMegapixels) MP")
    }

    /// RAW-only photo settings keep the flash off (see `CameraModel.capturePhoto`),
    /// so the viewfinder shows "off" and disables the control while ProRAW is active.
    private var effectiveFlashSetting: CameraModel.FlashSetting {
        rawBadgeActive ? .off : camera.flashSetting
    }

    private var flashSymbol: String {
        switch effectiveFlashSetting {
        case .auto: return "bolt.badge.automatic.fill"
        case .on: return "bolt.fill"
        case .off: return "bolt.slash.fill"
        }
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
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Palette.amber)
                            .frame(width: 6, height: 6)
                        Text("\(library.title(for: id)) · \(Fmt.percent(settings.primaryIntensity))")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .glassPill(interactive: false, fallbackFill: Color.black.opacity(0.5), fallbackStroke: false)
                }
                Spacer()
            }
            Spacer()
        }
        .padding(12)
        .allowsHitTesting(false)
    }

    private var bottomOverlay: some View {
        VStack(spacing: 8) {
            ZoomControl(
                stops: camera.zoomStops,
                zoom: camera.zoomFactor,
                onSelect: { stop in
                    camera.setZoom(stop, snapLens: true)
                    Haptics.selection()
                },
                onScrub: { value in
                    camera.setZoom(value)
                }
            )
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
                        .foregroundStyle(Palette.ink)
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
        VStack(spacing: 10) {
            exposureRow
            lookStrip
            shutterRow
        }
        .padding(.top, 10)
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

    private var shutterRow: some View {
        HStack {
            Button {
                if let capture = camera.lastCapture {
                    reviewItem = capture
                }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Palette.raised)
                    if let capture = camera.lastCapture {
                        Image(uiImage: capture.thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Palette.textTertiary)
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
            .disabled(camera.lastCapture == nil)
            .accessibilityLabel(Text(L("查看最近拍摄的照片", "Review last capture")))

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
                            .tint(Palette.ink)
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

            IconButton(
                systemName: "arrow.triangle.2.circlepath.camera",
                size: 19,
                accessibilityLabel: L("切换前后摄像头", "Flip camera")
            ) {
                camera.toggleCamera()
            }
            .frame(width: 50, height: 50)
        }
        .padding(.horizontal, 26)
        .padding(.top, 2)
    }

    // MARK: - Actions

    private func capture() {
        let activeSettings = app.cameraSettings
        let request = CaptureRequest(
            settings: activeSettings,
            cubes: library.resolve(activeSettings),
            outputFormat: outputFormat,
            outputQuality: outputQuality,
            preferRAW: preferProRAW,
            keepOriginal: keepOriginal
        )
        camera.capturePhoto(request)
    }

    private func handleTap(at point: CGPoint, in size: CGSize) {
        guard camera.status == .running, size.width > 0, size.height > 0 else { return }
        let u = min(max(point.x / size.width, 0), 1)
        let v = min(max(point.y / size.height, 0), 1)
        // Portrait preview (u right, v down) → landscape device space (top-left origin).
        let devicePoint = CGPoint(x: v, y: 1 - u)
        camera.focus(atDevicePoint: devicePoint)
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

// MARK: - Film strip

/// Horizontal film strip under the viewfinder. Each chip previews the live
/// viewfinder frame graded with that look (rendered by `LiveLookStripStore`);
/// until the first frame arrives it falls back to the static colour swatch.
struct LookStripView: View {
    @EnvironmentObject private var app: AppModel
    /// Owned here (not by `CameraScreen`) so the ~3 Hz thumbnail refresh only
    /// re-evaluates the strip, never the viewfinder around it.
    @StateObject private var thumbnails = LiveLookStripStore()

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
                HStack(spacing: 8) {
                    LookStripChip(
                        title: L("原片", "Original"),
                        colors: LookSwatch.originalColors,
                        image: thumbnails.image(for: nil),
                        isSelected: settings.primaryLookID == nil
                    ) {
                        app.chooseLookForCamera(nil)
                        Haptics.selection()
                    }
                    .id("strip-none")

                    ForEach(orderedIDs, id: \.self) { id in
                        LookStripChip(
                            title: chipTitle(for: id),
                            colors: library.swatchColors(for: id),
                            image: thumbnails.image(for: id),
                            isSelected: settings.primaryLookID == id
                        ) {
                            app.chooseLookForCamera(id)
                            Haptics.selection()
                        }
                        .id("strip-\(id)")
                    }
                }
                .padding(.horizontal, 16)
            }
            .onAppear {
                thumbnails.start(app: app)
                if let id = settings.primaryLookID {
                    proxy.scrollTo("strip-\(id)", anchor: .center)
                }
            }
            .onDisappear {
                thumbnails.stop()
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
    let colors: [Color]
    var image: UIImage? = nil
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .transition(.opacity)
                    } else {
                        LookSwatch(colors: colors, cornerRadius: 10)
                    }
                }
                .frame(width: 50, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isSelected ? Palette.amber : Color.white.opacity(0.10),
                            lineWidth: isSelected ? 2 : 0.8
                        )
                )
                .animation(.easeOut(duration: 0.25), value: image == nil)
                Text(title)
                    .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? Palette.amber : Palette.textSecondary)
                    .lineLimit(1)
                    .frame(width: 62)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Capture review sheet

struct CaptureReviewSheet: View {
    let capture: CameraModel.CapturedReview
    @Environment(\.dismiss) private var dismiss
    @State private var share: SharePayload?

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            VStack(spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("拍摄完成", "Captured"))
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

                Image(uiImage: capture.image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Button {
                    share = SharePayload(items: [capture.image])
                } label: {
                    Label(L("分享成片", "Share"), systemImage: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Capsule().fill(Palette.amber))
                }
                .buttonStyle(.plain)
            }
            .padding(20)
        }
        .presentationDetents([.large])
        .presentationBackground(Palette.ink)
        .sheet(item: $share) { payload in
            ActivityView(items: payload.items)
        }
    }

    private var reviewSubtitle: String {
        switch (capture.usedRAW, capture.savedOriginal) {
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
