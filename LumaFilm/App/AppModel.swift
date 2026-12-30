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
    func chooseLookForCamera(_ id: String?) {
        guard let id else {
            cameraSettings.primaryLookID = nil
            return
        }
        cameraSettings.primaryLookID = id
        if let look = library.look(for: id) {
            cameraSettings.primaryIntensity = look.defaultIntensity
            cameraSettings.exposure = look.defaultExposure
        } else if library.isUserLUT(id), library.cube(for: id) != nil {
            cameraSettings.primaryIntensity = 1.0
        }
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
