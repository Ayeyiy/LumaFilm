import Combine
import SwiftUI

enum AppTab: Hashable {
    case camera
    case editor
    case looks
    case settings
}

/// Application-wide coordinator: owns the long-lived models shared by the tabs
/// (camera, editor, LUT library, preset store) and the persisted viewfinder look.
@MainActor
final class AppModel: ObservableObject {
    @Published var tab: AppTab = .camera

    /// Active appearance theme, persisted under `ui.theme`. Switching it only
    /// flips the preferred colour scheme in `LumaFilmApp`: every `Palette`
    /// token is a dynamic colour that re-resolves from the trait collection,
    /// so the whole UI (and the tab bar) follows without any other plumbing.
    @Published var theme: AppTheme {
        didSet {
            guard theme != oldValue else { return }
            UserDefaults.standard.set(theme.rawValue, forKey: Self.themeKey)
            // The lock-screen capture extension mirrors the app's theme too.
            syncLockedCaptureContext()
        }
    }

    static let themeKey = "ui.theme"

    let library: LUTLibrary
    let presets: PresetStore
    let camera: CameraModel
    let editor: EditorModel

    /// The look currently applied in the viewfinder; persisted between launches.
    @Published var cameraSettings: LookSettings {
        didSet {
            persistCameraSettings()
            camera.syncPreview(settings: cameraSettings, cubes: library.resolve(cameraSettings))
            syncLockedCaptureContext()
        }
    }

    /// Selected vintage-lens optical profile id ("helios44", …); nil = the
    /// standard lens. Independent of the film look, persisted separately.
    @Published var cameraLensID: String? {
        didSet {
            guard cameraLensID != oldValue else { return }
            if let id = cameraLensID {
                UserDefaults.standard.set(id, forKey: LensCatalog.storageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: LensCatalog.storageKey)
            }
            camera.syncLens(LensCatalog.profile(id: cameraLensID))
            syncLockedCaptureContext()
        }
    }

    private static let cameraSettingsKey = "camera.lookSettings.v1"
    private var cancellables = Set<AnyCancellable>()

    init(library: LUTLibrary = .shared, presets: PresetStore = .shared) {
        // Resolve display gamut support once on the main thread; render queues
        // only read the cached flag afterwards.
        ColorSpaceResolver.prepareOnMain()
        self.library = library
        self.presets = presets
        self.camera = CameraModel()
        self.editor = EditorModel(library: library)
        self.theme = AppTheme(rawValue: UserDefaults.standard.string(forKey: Self.themeKey) ?? "") ?? .dark
        self.cameraLensID = LensCatalog.profile(
            id: UserDefaults.standard.string(forKey: LensCatalog.storageKey)
        )?.id
        ThemeChrome.apply()

        // Restore the persisted viewfinder look first: every stored property
        // must be initialised before the Combine subscriptions below capture
        // `self` (the compiler rejects `self?.objectWillChange` before that).
        var loaded: LookSettings = .cameraDefault
        if let data = UserDefaults.standard.data(forKey: Self.cameraSettingsKey),
           let decoded = try? JSONDecoder().decode(LookSettings.self, from: data) {
            loaded = decoded.sanitized()
        }
        // Drop references to LUTs that are no longer installed.
        let available = Set(library.allLookIDs)
        if let id = loaded.primaryLookID, !available.contains(id) { loaded.primaryLookID = nil }
        if let id = loaded.secondaryLookID, !available.contains(id) { loaded.secondaryLookID = nil }
        // Migration: builds before 1.0.3 kept the film texture (grain /
        // halation / vignette / exposure trim) active in "原片" mode. "原片"
        // now means an untouched camera feed, so normalise a persisted
        // no-LUT look to fully neutral.
        if loaded.primaryLookID == nil, loaded.secondaryLookID == nil {
            loaded = .neutral
        }
        // One-time migration (v1.0.12): a persisted 0 % strength was almost
        // always left over from testing the strength slider, so the very first
        // launch restores the look's default strength. It must run only once:
        // a 0 % the user sets afterwards is a deliberate choice and has to
        // survive relaunches (the strength panel already shows "（原片）").
        let intensityMigrationKey = "develop.intensityMigrationDone"
        if !UserDefaults.standard.bool(forKey: intensityMigrationKey) {
            if let id = loaded.primaryLookID, loaded.primaryIntensity < 0.02 {
                loaded.primaryIntensity = library.look(for: id)?.defaultIntensity ?? 1.0
            }
            UserDefaults.standard.set(true, forKey: intensityMigrationKey)
        }
        // v1.0.20: film texture (grain / halation / vignette) is opt-in again;
        // clear values persisted by older builds once so the default look is
        // LUT + exposure only.
        // init does not trigger `didSet`, so the cleaned value must be written
        // back explicitly before the flag is set — otherwise the old blob
        // (grain 0.16 / halation 0.22 / vignette 0.08) came back on the next
        // launch while the migration was already skipped.
        let textureResetKey = "develop.filmTextureOffV1020b"
        let resetTexture = !UserDefaults.standard.bool(forKey: textureResetKey)
        if resetTexture {
            loaded.grain = 0
            loaded.halation = 0
            loaded.vignette = 0
            loaded.secondaryLookID = nil
        }
        // v1.0.23: the -0.9 EV exposure trim now lives inside the LUT step
        // (`RenderPipeline.applyLUT`), so a look at 0 % strength stays exactly
        // the untouched original. Undo the -0.9 EV that v1.0.22 wrote into the
        // exposure slider (only if it still holds that value).
        let exposureBiasKey = "develop.filmExposureBiasV1023"
        let resetExposure = !UserDefaults.standard.bool(forKey: exposureBiasKey)
        if resetExposure, abs(loaded.exposure + 0.9) < 0.06 {
            loaded.exposure = 0
        }
        cameraSettings = loaded
        camera.syncLens(LensCatalog.profile(id: cameraLensID))
        if resetTexture || resetExposure {
            persistCameraSettings()
            if resetTexture { UserDefaults.standard.set(true, forKey: textureResetKey) }
            UserDefaults.standard.set(true, forKey: exposureBiasKey)
        }

        // Re-publish child model changes through the environment object so that
        // every screen observing `AppModel` stays in sync with the camera,
        // the LUT catalogue and the formula library.
        camera.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        library.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        presets.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // Publish the restored look to the CameraCaptureIntent app context so a
        // lock-screen launch already has the right film.
        syncLockedCaptureContext()
    }

    private func persistCameraSettings() {
        guard let data = try? JSONEncoder().encode(cameraSettings) else { return }
        UserDefaults.standard.set(data, forKey: Self.cameraSettingsKey)
    }

    // MARK: - Camera Control / capture extension launch

    /// Brings the viewfinder to the front after the Camera Control button or
    /// the capture extension launched the app.
    ///
    /// The home-screen icon always opens on the camera tab, but a warm app may
    /// have been left on 暗房 / 胶片 / 设置 while backgrounded. Launching from
    /// the Camera Control button must land on the viewfinder with a running
    /// session — otherwise the hardware shutter receives no capture events
    /// and the app looks launched but cannot shoot.
    func handleCameraControlLaunch() {
        tab = .camera
        camera.start()
    }

    /// Consumes the flag `LumaFilmCaptureIntent.perform()` leaves when the
    /// system launches the app from the Camera Control button while unlocked.
    func consumeCameraControlLaunch() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: LumaFilmCameraControlLaunch.pendingKey) else { return }
        defaults.removeObject(forKey: LumaFilmCameraControlLaunch.pendingKey)
        handleCameraControlLaunch()
    }

    /// Pushes the viewfinder look + capture preferences into the
    /// `CameraCaptureIntent` app context (≤ 4 KB) so the Locked Camera Capture
    /// extension shoots with the same film, format and film-edge settings
    /// while the device stays locked. The extension has its own container and
    /// cannot read the app's `UserDefaults`, so this is the only shared state.
    func syncLockedCaptureContext() {
        guard #available(iOS 18.0, *) else { return }
        let defaults = UserDefaults.standard
        var prefs = LumaFilmCapturePreferences()
        if let format = defaults.string(forKey: "capture.outputFormat") { prefs.outputFormat = format }
        if let preferRAW = defaults.object(forKey: "capture.preferProRAW") as? Bool { prefs.preferRAW = preferRAW }
        prefs.rawMegapixels = defaults.integer(forKey: "capture.rawMegapixels")
        prefs.standardMegapixels = defaults.integer(forKey: "capture.standardMegapixels")
        if let keepOriginal = defaults.object(forKey: "capture.keepOriginal") as? Bool { prefs.keepOriginal = keepOriginal }
        if let edgeEnabled = defaults.object(forKey: "capture.filmEdgeEnabled") as? Bool { prefs.filmEdgeEnabled = edgeEnabled }
        if let gauge = defaults.string(forKey: "capture.filmEdgeGauge") { prefs.filmEdgeGauge = gauge }
        prefs.filmEdgeDate = defaults.bool(forKey: "capture.filmEdgeDate")
        let frame = defaults.integer(forKey: "capture.filmEdgeFrame")
        prefs.frameNumber = frame > 0 ? frame : 1
        prefs.mirrorFrontCamera = defaults.object(forKey: "camera.mirrorFrontCamera") as? Bool ?? true
        prefs.lensID = cameraLensID
        let context = LumaFilmCaptureContext(
            lookSettingsJSON: try? JSONEncoder().encode(cameraSettings),
            preferences: prefs,
            theme: theme.rawValue
        )
        Task { try? await LumaFilmCaptureIntent.updateAppContext(context) }
    }

    // MARK: - Camera look

    /// Selects a LUT (or `nil` for "Original") as the viewfinder's primary look,
    /// applying the bake's tuned intensity and exposure trim.
    ///
    /// "原片 / Original" is a true straight-out-of-camera mode: it clears the LUT
    /// *and* every tonal / texture adjustment (exposure trim, contrast, grain,
    /// halation, vignette …) so the viewfinder shows the untouched camera feed.
    /// Picking a film again restores the default film texture when none is set,
    /// so switching 原片 → 胶片 keeps the film look's grain / halation / vignette.
    func chooseLookForCamera(_ id: String?) {
        cameraSettings = cameraLook(bySelecting: id, from: cameraSettings)
    }

    /// Sets the strength of the active viewfinder look (0 = untouched frame,
    /// 1 = full film look). Persists with the camera settings and refreshes the
    /// viewfinder through `cameraSettings.didSet`.
    ///
    /// Assigns a whole new value (instead of mutating a member in place) so
    /// `@Published` and the `didSet` observer are guaranteed to fire on every
    /// change and push the new strength to `PreviewFrameStore`.
    func setPrimaryIntensity(_ value: Double) {
        guard cameraSettings.primaryLookID != nil else { return }
        let clamped = min(max(value, 0), 1)
        guard cameraSettings.primaryIntensity != clamped else { return }
        var next = cameraSettings
        next.primaryIntensity = clamped
        cameraSettings = next
    }

    /// Steps the active look's strength by `delta` (clamped to 0...1).
    func adjustPrimaryIntensity(by delta: Double) {
        setPrimaryIntensity(cameraSettings.primaryIntensity + delta)
    }

    /// The viewfinder look produced by picking `id` (`nil` = "原片") from `base`.
    /// Shared by `chooseLookForCamera` and the live film strip so every chip
    /// previews exactly what tapping it will show.
    func cameraLook(bySelecting id: String?, from base: LookSettings) -> LookSettings {
        guard let id else { return .neutral }
        var next = base
        // Film texture is opt-in: picking a look changes the LUT (and its
        // default exposure) only. Clearing these also drops values persisted
        // by older builds, so a look at 0 % equals the plain "原片" image.
        next.grain = 0
        next.halation = 0
        next.vignette = 0
        next.secondaryLookID = nil
        next.secondaryIntensity = 0.55
        // Tapping the already-selected chip must keep the strength the user
        // set (a 0 % look has to stay 0 %); only a different look resets it to
        // that look's default intensity / exposure.
        let sameLook = base.primaryLookID == id
        next.primaryLookID = id
        if let look = library.look(for: id) {
            if !sameLook {
                next.primaryIntensity = look.defaultIntensity
                next.exposure = look.defaultExposure
            }
        } else if library.isUserLUT(id), library.cube(for: id) != nil, !sameLook {
            next.primaryIntensity = 1.0
        }
        return next
    }

    /// Applies a saved formula in the viewfinder. Geometry (rotation, flip,
    /// crop) is stripped because those are editing-only decisions.
    func applyPresetToCamera(_ preset: LookPreset) {
        var settings = preset.settings.sanitized()
        settings.resetGeometry()
        // Same rule as picking a look from the strip: viewfinder uses the
        // primary LUT only and film texture stays opt-in.
        settings.grain = 0
        settings.halation = 0
        settings.vignette = 0
        settings.secondaryLookID = nil
        let available = Set(library.allLookIDs)
        if let id = settings.primaryLookID, !available.contains(id) { settings.primaryLookID = nil }
        if let id = settings.secondaryLookID, !available.contains(id) { settings.secondaryLookID = nil }
        cameraSettings = settings
    }

    // MARK: - Editor look

    /// Applies a LUT in the darkroom and switches to the editor tab.
    func applyLookToEditor(_ id: String?) {
        editor.applyLook(id: id)
        tab = .editor
    }

    /// Called after catalogue mutations so the live viewfinder re-resolves cubes.
    func libraryDidChange() {
        camera.syncPreview(settings: cameraSettings, cubes: library.resolve(cameraSettings))
    }
}
