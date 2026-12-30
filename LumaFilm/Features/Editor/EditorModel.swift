import CoreImage
import SwiftUI
import UIKit

/// Tool tabs shown below the editor canvas.
enum EditorTool: String, CaseIterable, Identifiable {
    case presets
    case look
    case light
    case color
    case texture
    case crop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .presets: return L("配方", "Formulas")
        case .look: return L("胶片", "Film")
        case .light: return L("光效", "Light")
        case .color: return L("色彩", "Colour")
        case .texture: return L("质感", "Texture")
        case .crop: return L("裁剪", "Crop")
        }
    }

    var symbol: String {
        switch self {
        case .presets: return "wand.and.stars"
        case .look: return "square.stack.3d.down.right.fill"
        case .light: return "sun.max.fill"
        case .color: return "paintpalette.fill"
        case .texture: return "sparkles"
        case .crop: return "crop.rotate"
        }
    }
}

/// A RAW / Apple ProRAW DNG kept on disk so the export sheet can write the
/// untouched original to Photos byte-for-byte (no re-encoding, no edits applied).
struct OriginalRAWFile: Equatable {
    let url: URL
    let byteCount: Int
    let uniformTypeIdentifier: String
}

/// The darkroom: one photo, a non-destructive `LookSettings` recipe, undo/redo
/// history and asynchronous Core Image preview rendering.
///
/// Preview strategy: the source is decoded once at full resolution (for export)
/// and once downscaled to 1600 px (for interactive previews). Every change
/// schedules a debounced render on `RenderService`; stale renders are cancelled.
@MainActor
final class EditorModel: ObservableObject {
    static let previewMaxDimension: CGFloat = 1600

    @Published var settings: LookSettings = .neutral
    @Published private(set) var previewImage: UIImage?
    @Published private(set) var originalPreview: UIImage?
    @Published private(set) var isLoadingPhoto = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var errorMessage: String?
    /// Changes whenever a new photo is loaded; keys thumbnail caches.
    @Published private(set) var photoToken = UUID()
    /// Small square base used by the LUT strip's live thumbnails.
    @Published private(set) var thumbnailBase: CIImage?
    /// Pixel size of the loaded photo (after orientation), for the export sheet.
    @Published private(set) var photoPixelSize: CGSize = .zero
    /// Set when the loaded photo is a RAW / Apple ProRAW DNG, so the export sheet
    /// can offer to save the untouched original file alongside the developed render.
    @Published private(set) var originalRAW: OriginalRAWFile?

    let library: LUTLibrary

    private(set) var fullImage: CIImage?
    private(set) var previewSource: CIImage?
    private var undoStack: [LookSettings] = []
    private var redoStack: [LookSettings] = []
    private var interactionStart: LookSettings?
    private var renderTask: Task<Void, Never>?
    private let historyLimit = 30

    init(library: LUTLibrary) {
        self.library = library
        Self.removeStaleOriginals()
    }

    /// Removes untouched-original copies left behind by a previous launch; the
    /// current photo re-creates one whenever a RAW / ProRAW DNG is opened.
    private static func removeStaleOriginals() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: AppDirectories.exports, includingPropertiesForKeys: nil) else { return }
        for url in items where url.lastPathComponent.hasPrefix("original-") {
            try? fm.removeItem(at: url)
        }
    }

    var hasPhoto: Bool { fullImage != nil }

    // MARK: - Loading

    func load(data: Data) {
        guard let image = RenderService.decode(data: data) else {
            errorMessage = L("无法读取这张照片，请换一张 JPEG / HEIC / PNG / ProRAW DNG 图片。",
                             "Could not read this photo. Try a JPEG, HEIC, PNG or ProRAW DNG image.")
            return
        }
        let uti = PhotoExporter.imageUTI(of: data)
        let isRAW = RenderService.isRAWType(uti)
        adopt(image, originalRAWData: isRAW ? data : nil, rawUTI: uti)
    }

    func load(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            errorMessage = L("无法读取所选图片文件。", "The selected image file could not be read.")
            return
        }
        load(data: data)
    }

    private func adopt(_ image: CIImage, originalRAWData: Data? = nil, rawUTI: String? = nil) {
        discardOriginalRAWFile()
        if let originalRAWData, let rawUTI, RenderService.isRAWType(rawUTI) {
            // Keep the untouched DNG on disk (never in memory) so the export sheet
            // can write it to Photos byte-for-byte without re-encoding.
            let ext = (rawUTI == "com.adobe.digital-negative" || rawUTI == "public.dng") ? "dng" : "raw"
            let url = AppDirectories.exports.appendingPathComponent("original-\(UUID().uuidString).\(ext)")
            if (try? originalRAWData.write(to: url, options: .atomic)) != nil {
                originalRAW = OriginalRAWFile(url: url, byteCount: originalRAWData.count, uniformTypeIdentifier: rawUTI)
            } else {
                originalRAW = nil
            }
        } else {
            originalRAW = nil
        }

        let normalized = RenderPipeline.normalize(image)
        fullImage = normalized
        photoToken = UUID()
        photoPixelSize = normalized.extent.size
        undoStack.removeAll()
        redoStack.removeAll()
        interactionStart = nil
        updateHistoryFlags()
        settings = .neutral
        previewImage = nil
        originalPreview = nil
        isLoadingPhoto = true
        errorMessage = nil

        // Downscale once for interactive previews.
        let extent = normalized.extent
        let longest = max(extent.width, extent.height)
        let prepared: CIImage
        if longest > Self.previewMaxDimension, longest > 0 {
            let scale = Self.previewMaxDimension / longest
            prepared = normalized.applyingFilter("CILanczosScaleTransform", parameters: [
                "inputScale": scale,
                "inputAspectRatio": 1.0,
            ])
        } else {
            prepared = normalized
        }
        previewSource = prepared
        thumbnailBase = ThumbnailProvider.squareBase(from: prepared, side: 140)
        ThumbnailProvider.shared.clear()
        refreshPreview(delayNanoseconds: 0)

        let token = photoToken
        Task { [weak self] in
            let original = await RenderService.shared.previewImage(
                prepared, settings: .neutral, cubes: ResolvedCubes(), maxDimension: Self.previewMaxDimension
            )
            guard let self, self.photoToken == token else { return }
            self.originalPreview = original
            self.isLoadingPhoto = false
        }
    }

    func clearPhoto() {
        renderTask?.cancel()
        discardOriginalRAWFile()
        fullImage = nil
        previewSource = nil
        thumbnailBase = nil
        previewImage = nil
        originalPreview = nil
        settings = .neutral
        undoStack.removeAll()
        redoStack.removeAll()
        interactionStart = nil
        photoPixelSize = .zero
        isLoadingPhoto = false
        updateHistoryFlags()
    }

    /// Removes the temporary original-RAW copy from disk.
    private func discardOriginalRAWFile() {
        if let raw = originalRAW {
            try? FileManager.default.removeItem(at: raw.url)
        }
        originalRAW = nil
    }

    // MARK: - Preview rendering

    /// Schedules a preview render. Rapid calls (slider drags) coalesce into the
    /// last one; a cancelled render never overwrites a newer preview.
    func refreshPreview(delayNanoseconds: UInt64 = 12_000_000) {
        guard let source = previewSource else { return }
        renderTask?.cancel()
        let snapshot = settings
        let cubes = library.resolve(snapshot)
        let token = photoToken
        renderTask = Task { [weak self] in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled else { return }
            let image = await RenderService.shared.previewImage(
                source, settings: snapshot, cubes: cubes, maxDimension: Self.previewMaxDimension
            )
            guard !Task.isCancelled, let self, self.photoToken == token else { return }
            if let image {
                self.previewImage = image
            }
        }
    }

    // MARK: - Bindings for sliders

    func binding(_ keyPath: WritableKeyPath<LookSettings, Double>) -> Binding<Double> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { newValue in
                guard self.settings[keyPath: keyPath] != newValue else { return }
                self.settings[keyPath: keyPath] = newValue
                self.refreshPreview()
            }
        )
    }

    /// For slider reset buttons: commits a single-parameter change as one undo step.
    func resetParameter(_ keyPath: WritableKeyPath<LookSettings, Double>, to value: Double) {
        commit(settings.with(keyPath, value))
    }

    func beginInteraction() {
        if interactionStart == nil {
            interactionStart = settings
        }
    }

    func endInteraction() {
        guard let start = interactionStart else { return }
        interactionStart = nil
        guard start != settings else { return }
        pushUndo(start)
    }

    // MARK: - Committing changes

    /// Applies a discrete change as one undoable step.
    func commit(_ newSettings: LookSettings) {
        let next = newSettings.sanitized()
        guard next != settings else { return }
        pushUndo(settings)
        settings = next
        refreshPreview(delayNanoseconds: 0)
    }

    private func pushUndo(_ state: LookSettings) {
        undoStack.append(state)
        if undoStack.count > historyLimit {
            undoStack.removeFirst(undoStack.count - historyLimit)
        }
        redoStack.removeAll()
        updateHistoryFlags()
    }

    private func updateHistoryFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(settings)
        settings = previous
        updateHistoryFlags()
        refreshPreview(delayNanoseconds: 0)
        Haptics.selection()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(settings)
        settings = next
        updateHistoryFlags()
        refreshPreview(delayNanoseconds: 0)
        Haptics.selection()
    }

    func resetAll() {
        commit(.neutral)
    }

    // MARK: - Look selection

    enum LookSlot {
        case primary
        case secondary
    }

    /// Applies a look id (or nil for Original) to the primary slot. Built-in
    /// looks bring their tuned intensity and exposure trim along.
    func applyLook(id: String?) {
        setLook(id, slot: .primary)
    }

    func setLook(_ id: String?, slot: LookSlot) {
        var next = settings
        switch slot {
        case .primary:
            next.primaryLookID = id
            if let id {
                if let look = library.look(for: id) {
                    next.primaryIntensity = look.defaultIntensity
                    next.exposure = look.defaultExposure
                } else {
                    next.primaryIntensity = 1.0
                }
            } else {
                next.primaryIntensity = 1.0
            }
        case .secondary:
            next.secondaryLookID = id
            if id != nil, settings.secondaryLookID == nil {
                next.secondaryIntensity = 0.55
            }
        }
        commit(next)
    }

    // MARK: - Geometry & toggles

    func rotateClockwise() {
        var next = settings
        next.rotationQuarterTurns = (next.rotationQuarterTurns + 1) % 4
        commit(next)
    }

    func toggleFlip() {
        var next = settings
        next.flipHorizontal.toggle()
        commit(next)
    }

    func setAspect(_ aspect: AspectRatio) {
        var next = settings
        next.aspectRatio = aspect
        commit(next)
    }

    func setMonochrome(_ enabled: Bool) {
        var next = settings
        next.monochrome = enabled
        commit(next)
    }

    /// Resets the parameters owned by one tool tab (undoable).
    func resetTool(_ tool: EditorTool) {
        var next = settings
        switch tool {
        case .presets:
            return
        case .look:
            next.primaryLookID = nil
            next.primaryIntensity = 1.0
            next.secondaryLookID = nil
        case .light:
            next.exposure = 0
            next.contrast = 0
            next.highlights = 0
            next.shadows = 0
            next.fade = 0
            next.warmth = 0
            next.tint = 0
        case .color:
            next.saturation = 0
            next.vibrance = 0
            next.monochrome = false
            next.sharpen = 0
        case .texture:
            next.grain = 0
            next.grainSize = 0.35
            next.halation = 0
            next.halationThreshold = 0.72
            next.halationRadius = 0.45
            next.vignette = 0
        case .crop:
            next.resetGeometry()
        }
        commit(next)
    }
}
