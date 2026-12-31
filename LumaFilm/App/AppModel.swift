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

    let library: LUTLibrary
    let presets: PresetStore
    let camera: CameraModel
    let editor: EditorModel

    /// The look currently applied in the viewfinder; persisted between launches.
    @Published var cameraSettings: LookSettings {
        didSet {
            persistCameraSettings()
            camera.syncPreview(settings: cameraSettings, cubes: library.resolve(cameraSettings))
        }
    }

    private static let cameraSettingsKey = "camera.lookSettings.v1"
    private var cancellables = Set<AnyCancellable>()

    init(library: LUTLibrary = .shared, presets: PresetStore = .shared) {
        // Resolve display gamut support once on the main thread; render queues
        // only read the cached flag afterwards.
        ColorSpaceResolver.prepareOnMain()
        // Measure once which gamma domain Core Image's CIColorCube really uses
        // on each render path (tiny probe render with the real Portra cube)
        // before any frame is drawn, so LUT lookups are adapted from the start.
        _ = LUTDomainProbe.stillModel
        _ = LUTDomainProbe.previewModel
        self.library = library
        self.presets = presets
        self.camera = CameraModel()
        self.editor = EditorModel(library: library)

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
        // A persisted 0 % strength is almost always left over from testing the
        // strength slider. Launching with the film look silently disabled
        // looks like "the film effect does nothing / went black", so restore
        // the look's default strength on launch (0 % still applies for the
        // current session when set from the strength panel).
        if let id = loaded.primaryLookID, loaded.primaryIntensity < 0.02 {
            loaded.primaryIntensity = library.look(for: id)?.defaultIntensity ?? 1.0
        }
        cameraSettings = loaded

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
    }

    private func persistCameraSettings() {
        guard let data = try? JSONEncoder().encode(cameraSettings) else { return }
        UserDefaults.standard.set(data, forKey: Self.cameraSettingsKey)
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
        guard abs(cameraSettings.primaryIntensity - clamped) > 0.0005 else { return }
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
        let defaults = LookSettings.cameraDefault
        if next.grain <= 0.001 && next.halation <= 0.001 && next.vignette <= 0.001 {
            next.grain = defaults.grain
            next.grainSize = defaults.grainSize
            next.halation = defaults.halation
            next.halationThreshold = defaults.halationThreshold
            next.halationRadius = defaults.halationRadius
            next.vignette = defaults.vignette
        }
        next.primaryLookID = id
        if let look = library.look(for: id) {
            next.primaryIntensity = look.defaultIntensity
            next.exposure = look.defaultExposure
        } else if library.isUserLUT(id), library.cube(for: id) != nil {
            next.primaryIntensity = 1.0
        }
        return next
    }

    /// Applies a saved formula in the viewfinder. Geometry (rotation, flip,
    /// crop) is stripped because those are editing-only decisions.
    func applyPresetToCamera(_ preset: LookPreset) {
        var settings = preset.settings.sanitized()
        settings.resetGeometry()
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
