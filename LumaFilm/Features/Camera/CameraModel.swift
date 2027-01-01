import AVFoundation
import CoreImage
import CoreMedia
import Photos
import UIKit

/// One physical camera lens offered as a viewfinder zoom choice.
struct CameraLens: Identifiable, Hashable {
    let id: String                  // AVCaptureDevice.uniqueID
    let deviceType: AVCaptureDevice.DeviceType
    let position: AVCaptureDevice.Position
    let displayName: String
    let displayFactor: Double       // 0.5, 1, 2, 3 ...
    let device: AVCaptureDevice

    var zoomLabel: String { Fmt.zoom(displayFactor) }

    static func == (lhs: CameraLens, rhs: CameraLens) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// One still-resolution choice offered by the active lens (12 / 24 / 48 MP).
struct CaptureResolution: Identifiable, Hashable {
    let megapixels: Int
    let width: Int
    let height: Int

    var id: Int { megapixels }
    /// e.g. "8064 × 6048"
    var dimensionText: String { "\(width) × \(height)" }
}

/// Owns the AVFoundation capture stack and everything the viewfinder shows:
/// lenses, digital zoom, tap-to-focus, exposure compensation, flash and photo
/// capture. Captured photos are developed through `CaptureProcessor` with the
/// look that was active at the moment the shutter was pressed.
///
/// Threading: `@Published` state is mutated on the main thread through
/// `publish(_:)`; session configuration, lens switching, zoom and capture run
/// on a private serial queue; frames arrive on a separate video queue and are
/// handed to `previewStore` by a non-isolated `FrameRelay`.
final class CameraModel: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    enum Status: Equatable {
        case idle
        case requestingPermission
        case unauthorized
        case interrupted
        case unavailable(String)
        case running
    }

    enum FlashSetting: String, CaseIterable {
        case auto, on, off

        var label: String {
            switch self {
            case .auto: return L("自动", "Auto")
            case .on: return L("开启", "On")
            case .off: return L("关闭", "Off")
            }
        }

        var next: FlashSetting {
            switch self {
            case .auto: return .on
            case .on: return .off
            case .off: return .auto
            }
        }
    }

    /// The finished photo kept for the thumbnail button and quick look.
    /// One entry of the in-app capture roll: every shot taken with the app as
    /// a film render. Untouched originals are saved to the system Photos
    /// library and never kept here.
    struct RollItem: Identifiable {
        enum Phase: Equatable { case developing, ready, failed }

        let id: UUID
        let createdAt: Date
        var phase: Phase = .developing
        /// Small preview kept in memory only while the archived original is
        /// unavailable (write failed); grid tiles decode from `reviewURL`.
        var thumbnail: UIImage?
        /// Render kept in memory when Photos did not return a placeholder.
        var reviewImage: UIImage?
        /// `localIdentifier` of the film render asset in the Photos library —
        /// the roll's source of truth (grid and detail read it from Photos).
        var assetIdentifier: String?
        /// Legacy sandbox file from builds ≤ v1.0.30 (no Photos identifier).
        var reviewURL: URL?
        var savedOriginal = false
        var usedRAW = false

        init(id: UUID, createdAt: Date = Date()) {
            self.id = id
            self.createdAt = createdAt
        }
    }

    // MARK: Published state

    let previewStore = PreviewFrameStore()

    @Published private(set) var status: Status = .idle
    @Published private(set) var lenses: [CameraLens] = []
    @Published private(set) var selectedLensID: String?
    @Published private(set) var cameraPosition: AVCaptureDevice.Position = .back
    @Published private(set) var isUsingFrontCamera = false
    /// Live zoom state observed only by the zoom bar (`ZoomControl`). Keeping
    /// it off `CameraModel`'s `objectWillChange` means a 60 Hz pinch / scrub
    /// stream re-renders a few pills instead of the whole camera screen, the
    /// film strip and the viewfinder wrapper on every gesture event.
    final class ZoomReadout: ObservableObject {
        @Published fileprivate(set) var factor: Double = 1.0
        @Published fileprivate(set) var stops: [Double] = [1.0]
    }

    let zoomReadout = ZoomReadout()

    /// Equivalent zoom relative to the 1× main camera (0.5× ... 8× on a
    /// triple-camera iPhone). Stepless: every value in between is valid.
    /// Deliberately not `@Published` — observers use `zoomReadout`.
    private(set) var zoomFactor: Double = 1.0

    /// Fixed stops for the active camera side (0.5×, 1×, 2×, 4×, 8× on iPhone 17 Pro).
    var zoomStops: [Double] {
        get { zoomReadout.stops }
        set {
            if zoomReadout.stops != newValue {
                zoomReadout.stops = newValue
            }
        }
    }

    /// Upper bound of the equivalent zoom (last fixed stop).
    @Published private(set) var maxZoomFactor: Double = 8.0
    @Published private(set) var exposureBias: Double = 0.0
    @Published private(set) var flashSetting: FlashSetting = .auto
    /// True when the current lens can capture Apple ProRAW (Pro iPhones, main lens).
    @Published private(set) var supportsProRAW = false
    /// Resolution the next ProRAW shot will use on the active lens: 48 on the
    /// 48 MP lenses of an iPhone 16/17/18 Pro, 12 on the front camera or a 12 MP
    /// telephoto. Zero until the session has resolved its active format.
    @Published private(set) var rawCaptureMegapixels = 0
    /// Resolution a flash-lit ProRAW shot will use (12 MP on a 48 MP lens):
    /// the pipeline fuses flash frames in the 12 MP path, matching the system
    /// Camera's "flash photos are always saved at 12 MP" rule.
    @Published private(set) var rawFlashCaptureMegapixels = 0
    /// Resolution buckets the active lens offers for ProRAW (12 MP, and 48 MP
    /// on a 48 MP lens) and for standard capture (12 MP, and 24 MP fused on a
    /// 48 MP lens). Drives the format picker panel.
    @Published private(set) var rawResolutionOptions: [CaptureResolution] = []
    @Published private(set) var standardResolutionOptions: [CaptureResolution] = []
    /// The physical back main camera's 48 MP-class still bucket (nil when the
    /// device has no 48 MP main). Published so the format panel can offer
    /// 48 MP while the virtual multi-camera is the session input.
    @Published private(set) var mainHighResOption: CaptureResolution?

    /// ProRAW resolutions the format panel offers: the active device's buckets
    /// plus, on 48 MP-capable back cameras, the physical main camera's 48 MP
    /// bucket (picking it switches the input to the physical main camera) and
    /// the virtual multi-camera's 24 MP bucket (picking it switches back).
    var offeredRawOptions: [CaptureResolution] {
        var options = rawResolutionOptions
        if let highRes = mainHighResOption {
            if !options.contains(where: { $0.megapixels == highRes.megapixels }) {
                options.append(highRes)
            }
            if !options.contains(where: { $0.megapixels == 24 }) {
                // 24 MP fused bucket of the virtual multi-camera: still
                // selectable while 48 MP mode holds the physical main camera.
                options.append(CaptureResolution(megapixels: 24, width: 5712, height: 4284))
            }
            options.sort { $0.megapixels < $1.megapixels }
        }
        return options
    }
    /// Resolution the next standard (HEIC / JPEG) shot will use: 24 on a Pro
    /// iPhone's 24 MP fused output, 12 on 12 MP lenses.
    @Published private(set) var standardCaptureMegapixels = 0
    /// True from the shutter press until the sensor has delivered the frame.
    /// The shutter button is locked only for this window.
    @Published private(set) var isCapturing = false
    /// True while a frame that has already been shot is being developed in
    /// the background (RAW decode -> film render -> encode -> Photos save).
    /// The shutter is free again at this point: the next photo can be taken
    /// while the previous one is still developing.
    @Published private(set) var isDeveloping = false
    /// In-app roll, newest first: shots of this session plus the archived
    /// film renders from earlier launches. Originals are never listed here.
    @Published private(set) var roll: [RollItem] = []
    @Published var errorMessage: String?

    // MARK: Capture stack

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.lumifilm.camera.session", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.lumifilm.camera.video", qos: .userInteractive)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var activeInput: AVCaptureDeviceInput?
    private var activeDevice: AVCaptureDevice?
    /// 48 MP mode: the back camera is connected to the physical main camera
    /// (48 MP still bucket, main-camera digital zoom only) instead of the
    /// virtual multi-camera. Session-queue confined; UI toggles it through
    /// `setHighResolutionMode(_:)`.
    private var highResolutionMode = false
    private var frameRelay: FrameRelay?
    private var processors: [Int64: AnyObject] = [:]
    /// Serial development chain (main-thread confined): frames are developed
    /// in capture order, one at a time, while the shutter stays available.
    private var developTail: Task<Void, Never>?
    private var developPending = 0
    private var isConfigured = false
    private var observers: [NSObjectProtocol] = []

    // MARK: Native subject tracking (focus priority)

    /// Native subject detections (face / body / cat / dog) drive the focus
    /// lock. `focusReadout` is observed only by the overlay box, so metadata
    /// updates at detection rate never re-render the whole camera screen.
    let focusReadout = FocusSubjectReadout()
    private let metadataOutput = AVCaptureMetadataOutput()
    private let metadataQueue = DispatchQueue(label: "com.lumifilm.camera.metadata", qos: .userInitiated)
    /// sessionQueue-confined tracking state.
    private var lastManualFocusAt: CFAbsoluteTime = 0
    private var trackedSubjectKind: FocusSubject.Kind?
    private var trackedDeviceRect: CGRect?
    private var trackedLastSeenAt: CFAbsoluteTime = 0
    private var pendingSubjectKind: FocusSubject.Kind?
    private var pendingSubjectHits = 0
    private var lastPublishedSubject: FocusSubject?
    private var lastPOIPushAt: CFAbsoluteTime = 0
    private var lastPushedPOI = CGPoint(x: 0.5, y: 0.5)
    /// True when the iOS 27+ system continuous-AF tracking is engaged on the
    /// active device (the camera then follows the subject itself after the
    /// first seed; older systems use the software follow loop below).
    private var systemTrackingActive = false
    /// True while a manual tap-to-focus holds priority (box hidden, subject
    /// lock paused); cleared when the four-second window expires.
    private var manualWindowActive = false
    private var lastAutoRecenterAt: CFAbsoluteTime = 0
    private var lastSubjectPublishAt: CFAbsoluteTime = 0
    /// How long a tap-to-focus keeps priority over subject tracking. Short
    /// enough that the camera returns to automatic tracking promptly.
    private static let manualFocusWindow: CFAbsoluteTime = 2.5
    /// Subject lock is released this long after the detector stops seeing it.
    private static let subjectDropoutHold: CFAbsoluteTime = 0.45
    /// Delegate-queue-only (`metadataQueue`) throttle for the detection feed.
    private var lastMetadataDispatchAt: CFAbsoluteTime = 0
    private var subjectAreaToken: NSObjectProtocol?
    private var observedSubjectDeviceID: String?

    // Stepless zoom state (session queue). `setZoom` coalesces rapid gesture
    // updates through `pendingZoom` so a pinch or scrub never queues a backlog
    // of lockForConfiguration / lens-switch work behind the camera pipeline.
    private var activeLens: CameraLens?
    private var availableLenses: [CameraLens] = []
    /// Fixed stops for `availableLenses`, cached so a 60 Hz zoom stream never
    /// re-sorts the lens list per gesture event.
    private var availableStops: [Double] = [1.0]
    /// One reusable `AVCaptureDeviceInput` per physical lens: swapping lenses
    /// then only removes / adds an existing input instead of reopening the
    /// device on every switch.
    private var inputCache: [String: AVCaptureDeviceInput] = [:]
    private struct ZoomRequest {
        var target: Double
        var snapLens: Bool
    }
    private let zoomLock = NSLock()
    private var pendingZoom: ZoomRequest?
    private var zoomDrainScheduled = false

    // MARK: - Init

    override init() {
        super.init()
        observeSession()
        loadRollFromArchive()
        PHPhotoLibrary.shared().register(self)
    }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        if let subjectAreaToken { NotificationCenter.default.removeObserver(subjectAreaToken) }
    }

    // MARK: - Lifecycle

    /// Requests permission if needed, configures the session once and starts it.
    /// Safe to call repeatedly (e.g. when returning to the foreground).
    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            prepareAndRun()
        case .notDetermined:
            publish { self.status = .requestingPermission }
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                DispatchQueue.main.async {
                    if granted {
                        self.prepareAndRun()
                    } else {
                        self.status = .unauthorized
                    }
                }
            }
        default:
            publish { self.status = .unauthorized }
        }
    }

    /// Stops the capture session (called when leaving the camera tab or backgrounding).
    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.clearTrackedSubjectState()
            self.previewStore.clear()
            self.publish {
                if self.status == .running || self.status == .interrupted {
                    self.status = .idle
                }
            }
        }
    }

    private func prepareAndRun() {
        let restoredZoom = zoomFactor
        sessionQueue.async { [weak self] in
            guard let self else { return }
            do {
                if !self.isConfigured {
                    try self.configureSession()
                    self.isConfigured = true
                }
                if !self.session.isRunning {
                    self.session.startRunning()
                }
                // startRunning() can settle the active format and the ProRAW
                // pixel formats; make sure the output ceiling matches before
                // publishing what the next shot will request.
                self.refreshCaptureSpec()
                let state = self.currentStateSnapshot()
                self.publish {
                    self.status = .running
                    self.apply(state)
                }
                // Re-apply the equivalent zoom (and its lens) after the session
                // (re)starts so returning to the app keeps the chosen framing.
                self.enqueueZoom(ZoomRequest(target: restoredZoom, snapLens: true))
                // availableRawPhotoPixelFormatTypes can populate a beat after
                // startRunning() returns; re-check so the ProRAW badge turns on.
                self.refreshProRAWSupport()
            } catch {
                self.publish {
                    self.status = .unavailable(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Session configuration (sessionQueue only)

    private struct LensState {
        let lenses: [CameraLens]
        let selectedID: String?
        let position: AVCaptureDevice.Position
        let maxZoom: Double
        let zoomStops: [Double]
        let supportsProRAW: Bool
        let rawMegapixels: Int
        let rawFlashMegapixels: Int
        let standardMegapixels: Int
        let rawOptions: [CaptureResolution]
        let standardOptions: [CaptureResolution]
    }

    private func currentStateSnapshot() -> LensState {
        let position = activeDevice?.position ?? .back
        let list = availableLenses.isEmpty ? Self.discoverLenses(position: position) : availableLenses
        let stops = availableStops.isEmpty ? Self.zoomStops(for: list, position: position) : availableStops
        let spec = captureSpec()
        return LensState(
            lenses: list,
            selectedID: activeLens?.id ?? activeDevice?.uniqueID,
            position: position,
            maxZoom: stops.last ?? 1.0,
            zoomStops: stops,
            supportsProRAW: proRAWFormat() != nil,
            rawMegapixels: spec.rawMegapixels,
            rawFlashMegapixels: spec.rawFlashMegapixels,
            standardMegapixels: spec.standardMegapixels,
            rawOptions: spec.rawOptions,
            standardOptions: spec.standardOptions
        )
    }

    private func apply(_ state: LensState) {
        lenses = state.lenses
        selectedLensID = state.selectedID
        cameraPosition = state.position
        isUsingFrontCamera = state.position == .front
        maxZoomFactor = state.maxZoom
        zoomStops = state.zoomStops
        supportsProRAW = state.supportsProRAW
        rawCaptureMegapixels = state.rawMegapixels
        rawFlashCaptureMegapixels = state.rawFlashMegapixels
        standardCaptureMegapixels = state.standardMegapixels
        rawResolutionOptions = state.rawOptions
        standardResolutionOptions = state.standardOptions
    }

    /// The Apple ProRAW pixel format for the active lens, or nil when the lens
    /// (front camera, ultra-wide, tele, non-Pro iPhone, iPad) cannot shoot ProRAW.
    private func proRAWFormat() -> OSType? {
        guard photoOutput.isAppleProRAWSupported, photoOutput.isAppleProRAWEnabled else { return nil }
        return photoOutput.availableRawPhotoPixelFormatTypes.first {
            AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }
    }

    // MARK: - High resolution capture (48 MP ProRAW / 24 MP standard)

    /// Still resolutions offered by the active format. `raw` is the largest
    /// bucket (48 MP on the wide / ultra-wide / tele of an iPhone 16/17/18 Pro,
    /// 12 MP on older or front cameras); `standard` is the largest bucket up to
    /// 24 MP, because the 48 MP bucket is reserved for ProRAW and standard
    /// HEIC / JPEG stays at the 24 MP fused output.
    private struct CaptureSpec {
        let raw: CMVideoDimensions?
        /// Largest bucket at or below 12 MP: the size a flash-lit ProRAW is
        /// delivered at (flash fusion runs in the 12 MP path).
        let rawFlash: CMVideoDimensions?
        let standard: CMVideoDimensions?
        let rawMegapixels: Int
        let rawFlashMegapixels: Int
        let standardMegapixels: Int
        /// Selectable buckets: ProRAW offers the 12 MP class plus the full-size
        /// bucket (12 / 48); standard offers 12 MP plus the fused ≤24 MP
        /// bucket (12 / 24); the 48 MP bucket stays ProRAW-only.
        let rawOptions: [CaptureResolution]
        let standardOptions: [CaptureResolution]
    }

    private static func pixelCount(_ dims: CMVideoDimensions) -> Int {
        Int(dims.width) * Int(dims.height)
    }

    private static func megapixels(_ dims: CMVideoDimensions?) -> Int {
        guard let dims else { return 0 }
        // 8064×6048 = 48.8 MP -> 48, 5712×4284 = 24.5 MP -> 24, 4032×3024 -> 12.
        return Int(Double(pixelCount(dims)) / 1_000_000.0)
    }

    private func captureSpec() -> CaptureSpec {
        guard let device = activeDevice else {
            return CaptureSpec(raw: nil, rawFlash: nil, standard: nil,
                               rawMegapixels: 0, rawFlashMegapixels: 0, standardMegapixels: 0,
                               rawOptions: [], standardOptions: [])
        }
        // Only the sizes the **active device's own format** advertises may be
        // used: `AVCapturePhotoOutput.maxPhotoDimensions` and every
        // `AVCapturePhotoSettings.maxPhotoDimensions` are validated against
        // this list and AVFoundation raises an NSException for anything else
        // (v1.0.25 crashed at launch doing exactly that with a 48 MP bucket
        // borrowed from the physical wide lens). A virtual multi-camera tops
        // out at 24 MP — the 48 MP bucket only exists on the physical
        // wide-angle device, so 48 MP is unavailable while the virtual camera
        // is the session input.
        let supported = device.activeFormat.supportedMaxPhotoDimensions
        guard !supported.isEmpty else {
            return CaptureSpec(raw: nil, rawFlash: nil, standard: nil,
                               rawMegapixels: 0, rawFlashMegapixels: 0, standardMegapixels: 0,
                               rawOptions: [], standardOptions: [])
        }
        let sorted = supported.sorted { Self.pixelCount($0) < Self.pixelCount($1) }
        let raw = sorted.last
        // 4032×3024 = 12.2 MP; the flash-fused ProRAW bucket sits at or below 13 MP.
        let rawFlash = sorted.last(where: { Self.pixelCount($0) <= 13_000_000 }) ?? sorted.first
        // 24 MP (5712×4284) sits well below 30 MP; the 48 MP bucket (48.8 MP) is above it.
        let standard = sorted.last(where: { Self.pixelCount($0) <= 30_000_000 }) ?? sorted.first

        func resolution(_ dims: CMVideoDimensions?) -> CaptureResolution? {
            guard let dims else { return nil }
            return CaptureResolution(megapixels: Self.megapixels(dims),
                                     width: Int(dims.width),
                                     height: Int(dims.height))
        }
        let small = resolution(rawFlash)
        var rawOptions: [CaptureResolution] = []
        if let small { rawOptions.append(small) }
        if let full = resolution(raw), !rawOptions.contains(where: { $0.megapixels == full.megapixels }) {
            rawOptions.append(full)
        }
        var standardOptions: [CaptureResolution] = []
        if let small { standardOptions.append(small) }
        if let fused = resolution(standard), !standardOptions.contains(where: { $0.megapixels == fused.megapixels }) {
            standardOptions.append(fused)
        }

        return CaptureSpec(
            raw: raw,
            rawFlash: rawFlash,
            standard: standard,
            rawMegapixels: Self.megapixels(raw),
            rawFlashMegapixels: Self.megapixels(rawFlash),
            standardMegapixels: Self.megapixels(standard),
            rawOptions: rawOptions,
            standardOptions: standardOptions
        )
    }

    /// The format bucket for an explicit resolution choice (12 / 24 / 48 MP).
    /// Falls back to the default largest bucket when `targetMegapixels` is 0
    /// or the active format has no bucket matching it.
    private func bucket(for targetMegapixels: Int, spec: CaptureSpec, raw: Bool) -> CMVideoDimensions? {
        let candidates: [CMVideoDimensions?] = raw ? [spec.rawFlash, spec.raw] : [spec.rawFlash, spec.standard]
        if targetMegapixels > 0,
           let match = candidates.compactMap({ $0 }).first(where: { Self.megapixels($0) == targetMegapixels }) {
            return match
        }
        return raw ? spec.raw : spec.standard
    }

    /// A requested dimension is only valid when the active format supports it
    /// and it does not exceed the photo output's configured maximum. Anything
    /// outside the active format's `supportedMaxPhotoDimensions` raises an
    /// NSException in AVFoundation, so the request is clamped into that list.
    private func usableDimension(_ dims: CMVideoDimensions?) -> CMVideoDimensions? {
        guard let dims else { return nil }
        let output = photoOutput.maxPhotoDimensions
        guard dims.width > 0, dims.height > 0,
              dims.width <= output.width, dims.height <= output.height else { return nil }
        return clampedPhotoOutputMaxDimensions(dims)
    }

    /// Still buckets the active device's current format accepts. For a virtual
    /// multi-camera this is at most 24 MP (12 / 24 MP); the 48 MP bucket only
    /// exists on the physical wide-angle device.
    private func activeSupportedDimensions() -> [CMVideoDimensions] {
        activeDevice?.activeFormat.supportedMaxPhotoDimensions ?? []
    }

    /// Clamps a requested still size into the active format's supported
    /// buckets: exact pixel match, else the largest bucket not larger than
    /// `dims`, else the smallest bucket. Returns nil only when the active
    /// format exposes no photo dimensions at all.
    private func clampedPhotoOutputMaxDimensions(_ dims: CMVideoDimensions?) -> CMVideoDimensions? {
        let supported = activeSupportedDimensions()
        guard !supported.isEmpty else { return nil }
        guard let dims else {
            return supported.max { Self.pixelCount($0) < Self.pixelCount($1) }
        }
        if let exact = supported.first(where: { Self.pixelCount($0) == Self.pixelCount(dims) }) {
            return exact
        }
        let notLarger = supported.filter { Self.pixelCount($0) <= Self.pixelCount(dims) }
        if let best = notLarger.max(by: { Self.pixelCount($0) < Self.pixelCount($1) }) {
            return best
        }
        return supported.min { Self.pixelCount($0) < Self.pixelCount($1) }
    }

    /// Raises the photo output's maximum photo dimensions to the largest size
    /// the active format supports (8064×6048 on an iPhone 16/17/18 Pro). Must
    /// run on `sessionQueue` outside a configuration block; the device's
    /// `activeFormat` settles when a configuration is committed, so this is
    /// called after every commit and only reconfigures when the value changed.
    /// Applies the active format's largest RAW bucket to the photo output.
    /// The caller must already be inside a `beginConfiguration()` /
    /// `commitConfiguration()` block — used by the lens swap and the ProRAW
    /// re-enable so a switch costs a single session reconfiguration instead
    /// of one per settings change.
    private func applyPhotoOutputMaxDimensions() {
        // Never write a size the active format does not list: the setter
        // throws an NSException for unsupported dimensions.
        guard let desired = clampedPhotoOutputMaxDimensions(captureSpec().raw) else { return }
        let current = photoOutput.maxPhotoDimensions
        if current.width == desired.width, current.height == desired.height { return }
        photoOutput.maxPhotoDimensions = desired
    }

    private func syncPhotoOutputMaxDimensions() {
        guard let desired = clampedPhotoOutputMaxDimensions(captureSpec().raw) else { return }
        let current = photoOutput.maxPhotoDimensions
        if current.width == desired.width, current.height == desired.height { return }
        session.beginConfiguration()
        applyPhotoOutputMaxDimensions()
        configureVideoConnection()
        configurePhotoConnection()
        session.commitConfiguration()
    }

    /// Re-reads the active format's resolution buckets and publishes the sizes
    /// the next ProRAW / standard shot will request.
    private func refreshCaptureSpec() {
        syncPhotoOutputMaxDimensions()
        let spec = captureSpec()
        publish {
            if self.rawCaptureMegapixels != spec.rawMegapixels {
                self.rawCaptureMegapixels = spec.rawMegapixels
            }
            if self.rawFlashCaptureMegapixels != spec.rawFlashMegapixels {
                self.rawFlashCaptureMegapixels = spec.rawFlashMegapixels
            }
            if self.standardCaptureMegapixels != spec.standardMegapixels {
                self.standardCaptureMegapixels = spec.standardMegapixels
            }
            if self.rawResolutionOptions != spec.rawOptions {
                self.rawResolutionOptions = spec.rawOptions
            }
            if self.standardResolutionOptions != spec.standardOptions {
                self.standardResolutionOptions = spec.standardOptions
            }
        }
    }

    /// Re-evaluates whether the active lens can shoot ProRAW. The photo
    /// output's raw format list is only populated once the session is running
    /// (and can lag slightly behind `startRunning()`), so this retries briefly
    /// and enables ProRAW on the fly if support shows up late.
    private func refreshProRAWSupport(retries: Int = 2) {
        sessionQueue.asyncAfter(deadline: .now() + (retries == 2 ? 0.25 : 0.75)) { [weak self] in
            guard let self else { return }
            if !self.photoOutput.isAppleProRAWEnabled, self.photoOutput.isAppleProRAWSupported {
                // One configuration block for both changes: enable ProRAW and
                // raise the photo output's resolution ceiling together.
                self.session.beginConfiguration()
                self.photoOutput.isAppleProRAWEnabled = true
                self.applyPhotoOutputMaxDimensions()
                self.configureVideoConnection()
                self.configurePhotoConnection()
                self.session.commitConfiguration()
            }
            // Enabling ProRAW / a late-settling active format can change the
            // supported resolution buckets; keep the output ceiling in sync.
            self.refreshCaptureSpec()
            let supported = self.proRAWFormat() != nil
            self.publish {
                if self.supportsProRAW != supported {
                    self.supportsProRAW = supported
                }
            }
            if !supported, retries > 0, self.photoOutput.isAppleProRAWEnabled {
                self.refreshProRAWSupport(retries: retries - 1)
            }
        }
    }

    private func configureSession() throws {
        session.beginConfiguration()
        let chosen: CameraLens
        do {
            session.sessionPreset = .photo

            // A 48 MP still bucket only exists on the physical back main
            // camera — the virtual multi-camera's formats top out at 24 MP.
            // Remember it so the format panel can offer 48 MP and switch the
            // input to the main camera when it is picked.
            let highResOption = Self.physicalMainLens().flatMap { lens -> CaptureResolution? in
                guard let dims = lens.device.activeFormat.supportedMaxPhotoDimensions
                    .filter({ Self.pixelCount($0) > 30_000_000 })
                    .max(by: { Self.pixelCount($0) < Self.pixelCount($1) }) else { return nil }
                return CaptureResolution(
                    megapixels: Self.megapixels(dims),
                    width: Int(dims.width),
                    height: Int(dims.height)
                )
            }
            publish { self.mainHighResOption = highResOption }

            var candidates = Self.backLenses(highResolution: highResolutionMode && highResOption != nil)
            if candidates.isEmpty {
                candidates = Self.discoverLenses(position: .front)
            }
            guard let lens = candidates.first(where: { abs($0.displayFactor - 1.0) < 0.01 }) ?? candidates.first else {
                throw CameraError.noCamera
            }
            // Connect the video input FIRST. Apple's ProRAW guide requires
            // querying `isAppleProRAWSupported` on a photo output that is
            // attached to a session with a connected video source; querying it
            // while the session still had no input always returned false, so
            // `isAppleProRAWEnabled` stayed off and every shot fell back to
            // "标准" (standard HEIC/JPEG).
            try swapInput(to: lens.device)
            chosen = lens
            activeLens = lens
            availableLenses = candidates
            availableStops = Self.isHighResolutionLensSet(candidates)
                ? Self.digitalZoomStops(for: candidates[0])
                : Self.cappedStops(Self.zoomStops(for: candidates, position: chosen.position), for: chosen)

            videoOutput.alwaysDiscardsLateVideoFrames = true
            // Ask AVFoundation for preview-sized buffers (about screen size)
            // instead of the full 4K sensor frames. The live viewfinder can
            // never show more than the display, and shrinking 12 MP BGRA
            // frames on the GPU every frame was the main source of preview
            // stutter; the photo output is unaffected and still captures at
            // full resolution.
            videoOutput.automaticallyConfiguresOutputBufferDimensions = false
            videoOutput.deliversPreviewSizedOutputBuffers = true
            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            let relay = FrameRelay(store: previewStore)
            videoOutput.setSampleBufferDelegate(relay, queue: videoQueue)
            frameRelay = relay
            guard session.canAddOutput(videoOutput) else { throw CameraError.configurationFailed }
            session.addOutput(videoOutput)

            guard session.canAddOutput(photoOutput) else { throw CameraError.configurationFailed }
            session.addOutput(photoOutput)

            // Native subject metadata (faces, human bodies, cats / dogs)
            // drives the autofocus subject lock — see `processMetadata`.
            if session.canAddOutput(metadataOutput) {
                session.addOutput(metadataOutput)
                metadataOutput.setMetadataObjectsDelegate(self, queue: metadataQueue)
                applyMetadataObjectTypes()
            }
            // Apple ProRAW must be enabled before the session starts (it adds an
            // entry to availableRawPhotoPixelFormatTypes on supported lenses).
            if photoOutput.isAppleProRAWSupported {
                photoOutput.isAppleProRAWEnabled = true
            }
            photoOutput.maxPhotoQualityPrioritization = .quality
            // Responsive capture lets the next shot begin as soon as the
            // previous exposure is done (its processing overlaps), and fast
            // capture prioritization adapts rapid-fire bursts down to balanced
            // quality — the two levers behind a fast shutter.
            if photoOutput.isResponsiveCaptureSupported {
                photoOutput.isResponsiveCaptureEnabled = true
            }
            if photoOutput.isFastCapturePrioritizationSupported {
                photoOutput.isFastCapturePrioritizationEnabled = true
            }
            // The output defaults to the smallest resolution bucket (12 MP).
            // Raise its ceiling to the active format's largest bucket (48 MP on
            // a 16/17/18 Pro) before committing; per-shot settings then pick
            // 48 MP for ProRAW or 24 MP for standard captures.
            if let largest = clampedPhotoOutputMaxDimensions(captureSpec().raw) {
                photoOutput.maxPhotoDimensions = largest
            }
            // Connections exist as soon as inputs and outputs are attached, so
            // lock their orientation inside the configuration block as well:
            // settings applied only after a commit were lost when the session
            // rebuilt its connections for a swapped input.
            configureVideoConnection()
            configurePhotoConnection()
        } catch {
            session.commitConfiguration()
            throw error
        }
        session.commitConfiguration()

        // Everything below runs after the configuration is committed.
        configureConnections(position: chosen.position)
        applyDeviceDefaults(chosen.device, zoom: Self.rawZoom(forDisplay: 1.0, lens: chosen))
        applyMetadataObjectTypes()
        syncPhotoOutputMaxDimensions()
        let state = currentStateSnapshot()
        DispatchQueue.main.async { [weak self] in
            self?.apply(state)
        }
    }

    /// Must be called between `beginConfiguration()` and `commitConfiguration()`.
    private func swapInput(to device: AVCaptureDevice) throws {
        let previous = activeInput
        if let previous {
            session.removeInput(previous)
        }
        var selected: AVCaptureDeviceInput?
        if let cached = inputCache[device.uniqueID], session.canAddInput(cached) {
            session.addInput(cached)
            selected = cached
        } else {
            let fresh = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(fresh) {
                session.addInput(fresh)
                inputCache[device.uniqueID] = fresh
                selected = fresh
            }
        }
        guard let selected else {
            if let previous {
                session.addInput(previous)
            }
            throw CameraError.cannotUseLens
        }
        activeInput = selected
        activeDevice = device
    }

    /// Locks every connection to the portrait-only UI and tells the preview
    /// store how to orient raw sensor frames.
    ///
    /// The video data output connection is deliberately kept at rotation 0 and
    /// unmirrored: rotation set on that connection was lost whenever the
    /// session reconfigured for a lens / camera swap, leaving the preview
    /// rotated (front camera) or flipping between portrait and landscape frames
    /// (lens switch). Preview orientation (rotation + front mirroring) is
    /// applied per frame in `PreviewRenderer` / the live strip instead. Stills
    /// keep their portrait lock on the photo connection, which is re-asserted
    /// on every configuration cycle.
    private func configureConnections(position: AVCaptureDevice.Position) {
        configureVideoConnection()
        configurePhotoConnection()
        previewStore.updateOrientation(front: position == .front)
        // Freshly rebuilt connections can report their supported rotation
        // angles a beat after the commit; re-assert once the dust settles.
        sessionQueue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.configureVideoConnection()
            self?.configurePhotoConnection()
        }
    }

    /// Must be called on `sessionQueue` (inside or after a configuration block).
    private func configureVideoConnection() {
        guard let connection = videoOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(0) {
            connection.videoRotationAngle = 0
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    /// Must be called on `sessionQueue` (inside or after a configuration block).
    private func configurePhotoConnection() {
        preparePhotoConnection(forRaw: false)
    }

    /// Sets the photo connection orientation for the next capture.
    ///
    /// Standard photos: `AVCapturePhotoOutput` applies sensor orientation
    /// compensation on the iPhone 17 / Air / 17 Pro Center Stage front camera
    /// (default on iOS 26), delivering pixels in the legacy landscape-left
    /// shape, so the 90° EXIF rotation still makes them upright everywhere.
    /// RAW photos are never compensated: when the raw frames arrive in portrait
    /// shape (the portrait-mounted front sensor) the DNG is already upright and
    /// asking for 90° would rotate it sideways, so it gets 0°.
    private func preparePhotoConnection(forRaw raw: Bool) {
        let portraitSensor = previewStore.rawSensorIsPortrait() ?? false
        let angle: CGFloat = (raw && portraitSensor) ? 0 : 90
        guard let connection = photoOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    private func applyDeviceDefaults(_ device: AVCaptureDevice, zoom: Double? = nil) {
        observeSubjectAreaChanges(for: device)
        guard let _ = try? device.lockForConfiguration() else { return }
        // iOS 27+ system continuous autofocus tracking: follows the subject at
        // `focusPointOfInterest` and keeps it in focus while it moves. The
        // selectors are resolved at runtime so the same build still compiles
        // with the iOS 26 SDK and simply skips this on older systems (the
        // software follow loop in `processMetadata` covers them). Re-applying
        // continuous focus below engages it.
        systemTrackingActive = enableSystemAutoFocusTracking(on: device)
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
        // A focus point left over from another lens / camera side must not
        // leak into the new input: start centred.
        if device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
        }
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            device.whiteBalanceMode = .continuousAutoWhiteBalance
        }
        // Scene-change monitoring: when the scene shifts drastically (near →
        // far, light swing) iOS asks the camera to re-run autofocus instead of
        // staying on the old distance; see `subjectAreaDidChange()`.
        device.isSubjectAreaChangeMonitoringEnabled = true
        if let zoom {
            let upper = Double(device.maxAvailableVideoZoomFactor)
            let lower = max(1.0, Double(device.minAvailableVideoZoomFactor))
            device.videoZoomFactor = CGFloat(min(max(zoom, lower), upper))
        }
        device.unlockForConfiguration()
        clearTrackedSubjectState()
    }

    /// Opts the device into the iOS 27+ system continuous autofocus tracking
    /// when its active format supports it. Must run inside `lockForConfiguration`.
    /// Uses runtime selectors so the build works with the iOS 26 SDK too.
    private func enableSystemAutoFocusTracking(on device: AVCaptureDevice) -> Bool {
        let format = device.activeFormat
        let supportedSelector = NSSelectorFromString("isContinuousAutoFocusTrackingSupported")
        guard format.responds(to: supportedSelector),
              (format.value(forKey: "continuousAutoFocusTrackingSupported") as? Bool) == true else {
            return false
        }
        let enableSelector = NSSelectorFromString("setContinuousAutoFocusTrackingEnabled:")
        guard device.responds(to: enableSelector) else { return false }
        device.setValue(true, forKey: "continuousAutoFocusTrackingEnabled")
        return true
    }

    // MARK: - Lens discovery

    static func discoverLenses(position: AVCaptureDevice.Position) -> [CameraLens] {
        // Back camera: prefer ONE virtual multi-camera device (triple / dual-wide
        // / dual). Its `videoZoomFactor` spans 0.5×…telephoto and the system
        // switches the physical lenses internally as the factor crosses the
        // switch-over points, so zooming never reconfigures the capture session
        // — the same approach as the system camera app. Every stop below is a
        // `CameraLens` that shares that single device.
        if position == .back, let virtual = virtualBackDevice() {
            let lenses = virtualLenses(for: virtual)
            if !lenses.isEmpty { return lenses }
        }
        // Front camera (or a single-lens back camera): one physical device,
        // exactly as before.
        let types: [AVCaptureDevice.DeviceType] = position == .front
            ? [.builtInWideAngleCamera]
            : [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera]
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: position)
        let devices = discovery.devices
        guard !devices.isEmpty else { return [] }
        let wide = devices.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? devices[0]
        let wideFOV = Double(wide.activeFormat.videoFieldOfView)
        let wideID = wide.uniqueID

        var lenses: [CameraLens] = devices.map { device in
            var factor = 1.0
            if device.uniqueID != wideID {
                let fov = Double(device.activeFormat.videoFieldOfView)
                if fov > 1, wideFOV > 1 {
                    let halfWide = tan(wideFOV * .pi / 360)
                    let halfLens = tan(fov * .pi / 360)
                    if halfLens > 0.001 {
                        factor = Self.snapFactor(halfWide / halfLens)
                    }
                } else if device.deviceType == .builtInUltraWideCamera {
                    factor = 0.5
                } else if device.deviceType == .builtInTelephotoCamera {
                    factor = 2.0
                }
            }
            return CameraLens(
                id: device.uniqueID,
                deviceType: device.deviceType,
                position: device.position,
                displayName: device.localizedName,
                displayFactor: factor,
                device: device
            )
        }
        lenses.sort { $0.displayFactor < $1.displayFactor }
        return lenses
    }

    /// The physical back main (wide-angle) camera as a lens, when its format
    /// exposes a 48 MP-class still bucket — the only device that carries one.
    private static func physicalMainLens() -> CameraLens? {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .back
        )
        guard let device = discovery.devices.first else { return nil }
        let hasHighRes = device.activeFormat.supportedMaxPhotoDimensions.contains {
            pixelCount($0) > 30_000_000
        }
        guard hasHighRes else { return nil }
        return CameraLens(
            id: device.uniqueID,
            deviceType: device.deviceType,
            position: device.position,
            displayName: device.localizedName,
            displayFactor: 1.0,
            device: device
        )
    }

    /// Back-camera lens list: the single physical main camera while 48 MP mode
    /// is requested (and the hardware supports it), otherwise the virtual
    /// multi-camera whose zoom spans ultra-wide → wide → tele seamlessly.
    private static func backLenses(highResolution: Bool) -> [CameraLens] {
        if highResolution, let main = physicalMainLens() { return [main] }
        return discoverLenses(position: .back)
    }

    /// True when `lenses` is the single physical main camera of 48 MP mode.
    private static func isHighResolutionLensSet(_ lenses: [CameraLens]) -> Bool {
        lenses.count == 1 && !isVirtualCamera(lenses[0].device) && lenses[0].displayFactor == 1.0
    }

    /// Zoom stops for 48 MP mode: main-camera digital zoom steps capped by the
    /// device's maximum video zoom factor.
    private static func digitalZoomStops(for lens: CameraLens) -> [Double] {
        let maxDisplay = Double(lens.device.maxAvailableVideoZoomFactor) * baseDisplayZoom(for: lens.device)
        let candidates: [Double] = [1.0, 2.0, 4.0, 8.0]
        let filtered = candidates.filter { $0 <= maxDisplay + 0.01 }
        return filtered.isEmpty ? [1.0] : filtered
    }

    /// The back camera's virtual multi-camera, in order of preference:
    /// triple (ultra-wide + wide + tele), dual-wide (ultra-wide + wide),
    /// dual (wide + tele), then the plain wide-angle on single-lens devices.
    private static func virtualBackDevice() -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera,
        ]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types, mediaType: .video, position: .back
        )
        for type in types {
            if let device = discovery.devices.first(where: { $0.deviceType == type }) {
                return device
            }
        }
        return nil
    }

    /// Display-equivalent zoom stops that one virtual device exposes.
    ///
    /// Only the physical stop values are produced (base / 1× / telephoto);
    /// `zoomStops(for:position:)` adds the 2× main crop and the 2× tele crop on
    /// top, exactly as it did for the separate physical lenses.
    private static func virtualLenses(for device: AVCaptureDevice) -> [CameraLens] {
        let base = baseDisplayZoom(for: device)
        let physical = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
            mediaType: .video, position: .back
        ).devices
        let wide = physical.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? physical.first
        let wideFOV = Double(wide?.activeFormat.videoFieldOfView ?? 0)

        var factors: Set<Double> = [base, 1.0]
        for lens in physical where lens.deviceType == .builtInTelephotoCamera {
            let fov = Double(lens.activeFormat.videoFieldOfView)
            var factor = 2.0
            if fov > 1, wideFOV > 1 {
                let halfWide = tan(wideFOV * .pi / 360)
                let halfLens = tan(fov * .pi / 360)
                if halfLens > 0.001 { factor = snapFactor(halfWide / halfLens) }
            }
            if factor >= 1.9 { factors.insert(factor) }
        }
        return factors.sorted().map { factor in
            CameraLens(
                id: "\(device.uniqueID)#\(factor)",
                deviceType: device.deviceType,
                position: device.position,
                displayName: device.localizedName,
                displayFactor: factor,
                device: device
            )
        }
    }

    /// Drops stops the device cannot reach: a virtual camera's
    /// `maxAvailableVideoZoomFactor` can top out below the nominal top stop
    /// (e.g. a 15× raw limit = 7.5× on a 0.5×-based triple camera), and a stop
    /// above the device limit would never be reachable.
    private static func cappedStops(_ stops: [Double], for lens: CameraLens) -> [Double] {
        let maxDisplay = Double(lens.device.maxAvailableVideoZoomFactor) * baseDisplayZoom(for: lens.device)
        let filtered = stops.filter { $0 <= maxDisplay + 0.01 }
        return filtered.isEmpty ? stops : filtered
    }

    /// Display-equivalent zoom of a device's widest lens. A virtual camera's
    /// `videoZoomFactor` is expressed relative to its widest constituent:
    /// 1.0 = 0.5× for the triple / dual-wide cameras, 1.0 = 1× for the dual
    /// camera and a plain wide-angle lens.
    static func baseDisplayZoom(for device: AVCaptureDevice) -> Double {
        switch device.deviceType {
        case .builtInTripleCamera, .builtInDualWideCamera: return 0.5
        default: return 1.0
        }
    }

    static func isVirtualCamera(_ device: AVCaptureDevice) -> Bool {
        switch device.deviceType {
        case .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera: return true
        default: return false
        }
    }

    /// Converts a display-equivalent zoom (0.5 = ultra-wide … 1 = main …) into
    /// the device's raw `videoZoomFactor`: virtual cameras are relative to
    /// their widest constituent, physical lenses relative to their own field
    /// of view.
    static func rawZoom(forDisplay display: Double, lens: CameraLens) -> Double {
        if isVirtualCamera(lens.device) {
            return display / max(baseDisplayZoom(for: lens.device), 0.01)
        }
        return max(1.0, display / max(lens.displayFactor, 0.01))
    }

    /// Rounds a computed focal ratio to a familiar camera-badge value.
    static func snapFactor(_ raw: Double) -> Double {
        let candidates: [Double] = [0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 5.0, 6.0]
        var best = candidates[0]
        var bestDelta = Double.greatestFiniteMagnitude
        for candidate in candidates {
            let delta = abs(candidate - raw)
            if delta < bestDelta {
                bestDelta = delta
                best = candidate
            }
        }
        return best
    }

    /// Fixed zoom stops (equivalent, relative to the 1× main camera) for the
    /// active side of the device. A triple-camera iPhone (17 Pro / 16 Pro / 15
    /// Pro ...) exposes 0.5×, 1×, 2× (main crop), the telephoto stop (4× on
    /// 17 Pro, 5× on 16 Pro, 3× on 15 Pro) and a 2× tele crop (8× / 10× / 6×).
    static func zoomStops(for lenses: [CameraLens], position: AVCaptureDevice.Position) -> [Double] {
        let factors = lenses.map(\.displayFactor).sorted()
        var stops: [Double] = []
        if let ultra = factors.first(where: { $0 < 0.95 }) {
            stops.append(ultra)
        }
        stops.append(1.0)
        stops.append(2.0)
        if position == .back, let tele = factors.last(where: { $0 >= 1.9 }) {
            // A 2× telephoto duplicates the 2× main crop; keep its 2× crop
            // (4×) but never emit a stop twice — the strip keys pills by value
            // and the log ruler needs strictly increasing stop positions.
            if let last = stops.last, tele - last > 0.001 {
                stops.append(tele)
            }
            let teleCrop = tele * 2.0
            if let last = stops.last, teleCrop - last > 0.001 {
                stops.append(teleCrop)
            }
        }
        return stops
    }

    /// Picks the physical lens that should serve an equivalent zoom value.
    /// `snap` is used by the fixed-stop buttons so 1× is always the main camera
    /// and 4× is always the telephoto; without it small hysteresis bands keep a
    /// pinch that hovers around a boundary from reconfiguring the session.
    static func lens(forZoom zoom: Double, in lenses: [CameraLens], current: CameraLens?, snap: Bool) -> CameraLens? {
        let sorted = lenses.sorted { $0.displayFactor < $1.displayFactor }
        guard let first = sorted.first else { return nil }
        if snap {
            var pick = first
            for lens in sorted where lens.displayFactor <= zoom + 0.001 {
                pick = lens
            }
            return pick
        }
        let main = sorted.first(where: { abs($0.displayFactor - 1.0) < 0.05 }) ?? first
        if let ultra = sorted.first(where: { $0.displayFactor < 0.95 }) {
            if zoom < 1.0 { return ultra }
            if current?.id == ultra.id, zoom < 1.06 { return ultra }
        }
        if let tele = sorted.last(where: { $0.displayFactor >= 1.9 }) {
            if zoom >= tele.displayFactor - 0.001 { return tele }
            if current?.id == tele.id, zoom >= tele.displayFactor * 0.94 { return tele }
        }
        return main
    }

    // MARK: - Lens switching

    /// Selects the lens whose native factor matches `lens.displayFactor` (used
    /// by zoom-stop buttons and the pinch engine via `setZoom`).
    func selectLens(_ lens: CameraLens) {
        setZoom(lens.displayFactor, snapLens: true)
    }

    /// Flips between the back camera group and the front camera.
    func toggleCamera() {
        let target: AVCaptureDevice.Position = cameraPosition == .back ? .front : .back
        let list = target == .back
            ? Self.backLenses(highResolution: highResolutionMode)
            : Self.discoverLenses(position: target)
        guard let lens = list.first(where: { abs($0.displayFactor - 1.0) < 0.2 }) ?? list.first else {
            errorMessage = L("没有可用的摄像头。", "No camera is available.")
            return
        }
        switchTo(lens: lens, list: list)
    }

    /// Switches the whole camera side (back ↔ front): swaps the input, resets
    /// zoom to 1× and refreshes the fixed stops for the new side.
    private func switchTo(lens: CameraLens, list: [CameraLens]?) {
        Haptics.selection()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let lenses = list ?? Self.discoverLenses(position: lens.position)
            let stops = Self.isHighResolutionLensSet(lenses)
                ? Self.digitalZoomStops(for: lenses[0])
                : Self.cappedStops(Self.zoomStops(for: lenses, position: lens.position), for: lens)
            self.availableLenses = lenses
            self.availableStops = stops
            self.clearPendingZoom()
            guard self.reconfigureInput(to: lens, zoom: 1.0) else { return }
            self.publish {
                self.lenses = lenses
                self.selectedLensID = lens.id
                self.cameraPosition = lens.position
                self.isUsingFrontCamera = lens.position == .front
                self.zoomFactor = 1.0
                self.zoomReadout.factor = 1.0
                self.zoomStops = stops
                self.exposureBias = 0.0
                self.maxZoomFactor = stops.last ?? 1.0
                self.supportsProRAW = self.proRAWFormat() != nil
            }
            // Raw format availability can change with the lens (and can settle
            // a moment after the configuration is committed); re-check.
            self.refreshProRAWSupport()
        }
    }

    // MARK: - 48 MP mode (physical main camera)

    /// Enters / leaves **48 MP mode**: the back camera's session input is
    /// switched to the physical main camera (which exposes the 48 MP still
    /// bucket, at the cost of main-camera digital zoom only) or back to the
    /// virtual multi-camera (seamless 0.5×–tele zoom, buckets up to 24 MP).
    /// Safe to call at any time; applied once the session is configured.
    func setHighResolutionMode(_ enabled: Bool) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let changed = self.highResolutionMode != enabled
            self.highResolutionMode = enabled
            guard changed, self.isConfigured, self.cameraPosition == .back else { return }
            self.reconfigureBackLenses()
        }
    }

    /// Runs on `sessionQueue`. Swaps the back input between the virtual
    /// multi-camera and the physical main camera (48 MP mode), keeping the
    /// current equivalent zoom when the destination device can reach it and
    /// clamping it into the new stop range otherwise.
    private func reconfigureBackLenses() {
        let target = zoomFactor
        var list: [CameraLens]
        if highResolutionMode, let main = Self.physicalMainLens() {
            list = [main]
        } else {
            highResolutionMode = false
            list = Self.discoverLenses(position: .back)
        }
        guard !list.isEmpty else { return }
        let stops = Self.isHighResolutionLensSet(list)
            ? Self.digitalZoomStops(for: list[0])
            : Self.cappedStops(Self.zoomStops(for: list, position: .back), for: list[0])
        let low = stops.first ?? 1.0
        let high = stops.last ?? 1.0
        let clamped = min(max(target, low), high)
        let lens = Self.lens(forZoom: clamped, in: list, current: nil, snap: false) ?? list[0]
        availableLenses = list
        availableStops = stops
        clearPendingZoom()
        if let device = activeDevice, device.uniqueID == lens.device.uniqueID {
            // Same capture device (single-lens phones, or already on the target
            // lens): just retune zoom & stops without touching the session.
            activeLens = lens
            applyDeviceDefaults(device, zoom: Self.rawZoom(forDisplay: clamped, lens: lens))
            refreshCaptureSpec()
        } else {
            guard reconfigureInput(to: lens, zoom: clamped) else { return }
        }
        publish {
            self.lenses = list
            self.selectedLensID = lens.id
            self.zoomStops = stops
            self.maxZoomFactor = stops.last ?? 1.0
            self.zoomFactor = clamped
            self.zoomReadout.factor = clamped
        }
        refreshProRAWSupport()
    }

    /// Replaces the capture input with `lens` on the session queue. When `zoom`
    /// is non-nil the new device gets that zoom factor in the same
    /// `lockForConfiguration` pass as its focus / exposure defaults, so a zoom
    /// driven lens switch only reconfigured the session once.
    private func reconfigureInput(to lens: CameraLens, zoom: Double?) -> Bool {
        session.beginConfiguration()
        do {
            try swapInput(to: lens.device)
            // A swapped input gets fresh connections at commit; assert the
            // orientation inside the block and again after it. The new lens
            // may offer different resolution buckets (48 MP main vs 12 MP
            // tele), so sync the photo output's ceiling in this same block —
            // a second begin/commit after the swap used to double the switch
            // latency.
            applyPhotoOutputMaxDimensions()
            applyMetadataObjectTypes()
            configureVideoConnection()
            configurePhotoConnection()
        } catch {
            session.commitConfiguration()
            publish {
                self.errorMessage = L("无法切换到该镜头。", "Could not switch to this lens.")
            }
            return false
        }
        session.commitConfiguration()
        activeLens = lens
        // The ceiling was synced inside the block above; this just republishes
        // the per-lens capture spec (the sync becomes a no-op unless the
        // active format settled to something else after the commit).
        refreshCaptureSpec()
        configureConnections(position: lens.position)
        applyDeviceDefaults(lens.device, zoom: zoom.map { Self.rawZoom(forDisplay: $0, lens: lens) })
        applyMetadataObjectTypes()
        return true
    }

    // MARK: - Zoom (stepless, 0.5× ... 8× equivalent)

    /// Sets an equivalent zoom factor relative to the 1× main camera. Values in
    /// between the fixed stops are valid; the lens (ultra-wide / main /
    /// telephoto) is picked automatically and swapped only when the zoom crosses
    /// a lens boundary. Updates are coalesced on the session queue so rapid
    /// pinch / scrub events never pile up.
    func setZoom(_ factor: Double, snapLens: Bool = false) {
        let stops = zoomStops
        let low = stops.first ?? 1.0
        let high = stops.last ?? 1.0
        let clamped = min(max(factor, low), high)
        let rounded = (clamped * 100).rounded() / 100
        if abs(zoomFactor - rounded) > 0.0005 {
            zoomFactor = rounded
            zoomReadout.factor = rounded
        }
        enqueueZoom(ZoomRequest(target: rounded, snapLens: snapLens))
    }

    private func enqueueZoom(_ request: ZoomRequest) {
        zoomLock.lock()
        pendingZoom = request
        let schedule = !zoomDrainScheduled
        if schedule { zoomDrainScheduled = true }
        zoomLock.unlock()
        guard schedule else { return }
        sessionQueue.async { [weak self] in self?.drainZoom() }
    }

    private func drainZoom() {
        while true {
            zoomLock.lock()
            let request = pendingZoom
            pendingZoom = nil
            if request == nil { zoomDrainScheduled = false }
            zoomLock.unlock()
            guard let request else { return }
            applyZoom(request)
        }
    }

    private func clearPendingZoom() {
        zoomLock.lock()
        pendingZoom = nil
        zoomLock.unlock()
    }

    /// Runs on the session queue.
    private func applyZoom(_ request: ZoomRequest) {
        guard !availableLenses.isEmpty else { return }
        let stops = availableStops.isEmpty
            ? Self.zoomStops(for: availableLenses, position: availableLenses[0].position)
            : availableStops
        guard let low = stops.first, let high = stops.last else { return }
        let target = min(max(request.target, low), high)
        guard let lens = Self.lens(forZoom: target, in: availableLenses, current: activeLens, snap: request.snapLens) else { return }

        // Same capture device: all it takes is a new `videoZoomFactor`. On a
        // virtual multi-camera the system swaps the physical lens internally
        // at its own switch-over points, so crossing 0.5× / 1× / telephoto
        // costs no session reconfiguration — that is what makes the zoom feel
        // seamless.
        if let device = activeDevice, device.uniqueID == lens.device.uniqueID {
            if lens.id != activeLens?.id {
                activeLens = lens
                publish { self.selectedLensID = lens.id }
            }
            applyZoomStep(to: device, rawZoom: Self.rawZoom(forDisplay: target, lens: lens), snap: request.snapLens)
            return
        }

        // A different capture device (front ↔ back, or a single-lens phone):
        // the input has to be swapped, which does reconfigure the session.
        guard reconfigureInput(to: lens, zoom: target) else { return }
        publish {
            self.selectedLensID = lens.id
            self.supportsProRAW = self.proRAWFormat() != nil
        }
        // ProRAW availability can change with the device; re-check once the
        // new input has had a moment to settle.
        refreshProRAWSupport()
    }

    /// Locks `device` and applies `rawZoom` (a `videoZoomFactor`). Fixed-stop
    /// taps ease in over ~0.15 s with `ramp`; scrub steps write directly.
    private func applyZoomStep(to device: AVCaptureDevice, rawZoom: Double, snap: Bool) {
        guard let _ = try? device.lockForConfiguration() else { return }
        defer { device.unlockForConfiguration() }
        let upper = Double(device.maxAvailableVideoZoomFactor)
        let lower = max(1.0, Double(device.minAvailableVideoZoomFactor))
        let clamped = CGFloat(min(max(rawZoom, lower), upper))
        let current = device.videoZoomFactor
        if snap {
            guard abs(clamped - current) > 0.005 else { return }
            let duration: Float = 0.15
            let delta = Float(abs(clamped - current))
            let rate = max(delta / duration, 0.1)
            device.ramp(toVideoZoomFactor: clamped, withRate: rate)
        } else {
            device.videoZoomFactor = clamped
        }
    }

    // MARK: - Exposure & focus

    func setExposureBias(_ value: Double) {
        let clamped = min(max(value, -2.0), 2.0)
        exposureBias = clamped
        let device = activeDevice
        sessionQueue.async {
            guard let device, let _ = try? device.lockForConfiguration() else { return }
            defer { device.unlockForConfiguration() }
            let minBias = device.minExposureTargetBias
            let maxBias = device.maxExposureTargetBias
            if maxBias > minBias {
                device.setExposureTargetBias(Float(clamped), completionHandler: nil)
            }
        }
    }

    /// Tap-to-focus / tap-to-meter from the portrait viewfinder: `point` is
    /// normalised preview coordinates (0...1, origin top-left of the portrait
    /// preview, mirrored front preview included). Owns the orientation and
    /// front-mirroring maths so callers never pass sensor coordinates by hand.
    func focus(atPreviewUnit point: CGPoint) {
        let front = activeDevice?.position == .front
        let u = min(max(point.x, 0), 1)
        let v = min(max(point.y, 0), 1)
        focus(atDevicePoint: Self.devicePoint(fromPreviewUnit: CGPoint(x: u, y: v), front: front))
    }

    /// Tap-to-focus / tap-to-meter. `point` uses capture-device coordinates
    /// (0...1, origin top-left in the sensor's landscape orientation).
    /// Manual focus wins over the automatic subject lock for a short window.
    func focus(atDevicePoint point: CGPoint) {
        let x = min(max(point.x, 0.02), 0.98)
        let y = min(max(point.y, 0.02), 0.98)
        let device = activeDevice
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.lastManualFocusAt = CFAbsoluteTimeGetCurrent()
            self.manualWindowActive = true
            self.trackedSubjectKind = nil
            self.trackedDeviceRect = nil
            self.pendingSubjectKind = nil
            self.pendingSubjectHits = 0
            self.publishSubject(nil)
            guard let device, let _ = try? device.lockForConfiguration() else { return }
            defer { device.unlockForConfiguration() }

            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = CGPoint(x: x, y: y)
                // Changing the point of interest already starts a fresh scan
                // in both autoFocus and continuousAutoFocus, so do not bounce
                // through continuousAutoFocus first: that extra mode change
                // gave the preview a visible blip right as the focus settled.
                if device.isFocusModeSupported(.autoFocus) {
                    if device.focusMode != .autoFocus {
                        device.focusMode = .autoFocus
                    }
                } else if device.isFocusModeSupported(.continuousAutoFocus),
                          device.focusMode != .continuousAutoFocus {
                    device.focusMode = .continuousAutoFocus
                }
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = CGPoint(x: x, y: y)
                if device.isExposureModeSupported(.autoExpose) {
                    if device.exposureMode == .autoExpose || device.exposureMode == .locked {
                        device.exposureMode = .continuousAutoExposure
                    }
                    device.exposureMode = .autoExpose
                } else if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
            }
        }
    }

    /// Returns focus, metering and the automatic subject lock to the centre.
    func resetFocusAndExposure() {
        let device = activeDevice
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.clearTrackedSubjectState()
            guard let device else { return }
            self.recenterFocusAndExposure(device)
        }
    }

    // MARK: - Subject tracking (native face / body / pet detection → focus lock)

    private static func devicePoint(fromPreviewUnit p: CGPoint, front: Bool) -> CGPoint {
        // Portrait preview (u right, v down) → normalised sensor coordinates.
        // The front preview is mirrored on screen, so its mapping swaps the
        // horizontal complement: a tap on the face lands on the face.
        front ? CGPoint(x: p.y, y: p.x) : CGPoint(x: p.y, y: 1 - p.x)
    }

    private static func previewPoint(fromDevice p: CGPoint, front: Bool) -> CGPoint {
        front ? CGPoint(x: p.y, y: p.x) : CGPoint(x: 1 - p.y, y: p.x)
    }

    private static func previewRect(fromDeviceRect r: CGRect, front: Bool) -> CGRect {
        let a = previewPoint(fromDevice: CGPoint(x: r.minX, y: r.minY), front: front)
        let b = previewPoint(fromDevice: CGPoint(x: r.maxX, y: r.maxY), front: front)
        return CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    /// Maps a metadata object to its subject kind (nil for anything we do not
    /// track). Native detector classes only: face, human body (full + upper),
    /// cat / dog body (and head on iOS 26+).
    private static func subjectKind(of object: AVMetadataObject) -> FocusSubject.Kind? {
        if object is AVMetadataFaceObject { return .face }
        let type = object.type
        if type == .humanFullBody || type == .humanBody { return .person }
        if type == .catBody || type == .dogBody { return .animal }
        if #available(iOS 26.0, *), type == .catHead || type == .dogHead { return .animal }
        return nil
    }

    /// Subscribes the metadata output to every native detector the active
    /// device/format lets us use. Types missing from
    /// `availableMetadataObjectTypes` are skipped — assigning one that is not
    /// available raises an exception.
    private func applyMetadataObjectTypes() {
        let available = metadataOutput.availableMetadataObjectTypes
        guard !available.isEmpty else { return }
        var wanted: [AVMetadataObject.ObjectType] = [.face, .humanBody, .humanFullBody, .catBody, .dogBody]
        if #available(iOS 26.0, *) {
            wanted += [.catHead, .dogHead]
        }
        let supported = wanted.filter { available.contains($0) }
        guard !supported.isEmpty else { return }
        let current = metadataOutput.metadataObjectTypes ?? []
        if current != supported {
            metadataOutput.metadataObjectTypes = supported
        }
    }

    /// Watches the active device for large scene changes (pointing from a
    /// near subject to a far one, light swings). iOS itself restarts
    /// autofocus there; we only recentre when nothing is locked.
    private func observeSubjectAreaChanges(for device: AVCaptureDevice) {
        guard observedSubjectDeviceID != device.uniqueID else { return }
        if let token = subjectAreaToken {
            NotificationCenter.default.removeObserver(token)
            subjectAreaToken = nil
        }
        observedSubjectDeviceID = device.uniqueID
        subjectAreaToken = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.subjectAreaDidChangeNotification,
            object: device,
            queue: nil
        ) { [weak self] _ in
            self?.subjectAreaDidChange()
        }
    }

    private func subjectAreaDidChange() {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.activeDevice else { return }
            // Never fight a manual tap or an active subject lock, and ignore
            // bursts: handheld pans fire this notification constantly, and
            // recentring on each one made the lens visibly hunt and jump.
            if self.manualWindowActive { return }
            if self.trackedSubjectKind != nil { return }
            let now = CFAbsoluteTimeGetCurrent()
            guard now - self.lastAutoRecenterAt >= 1.5 else { return }
            self.lastAutoRecenterAt = now
            // Only re-arm continuous AF. iOS already restarts the focus scan
            // on a scene change; jumping the focus point back to the centre
            // here refocused on the wrong thing and read as a twitch.
            self.restoreContinuousFocus(device)
        }
    }

    private func recenterFocusAndExposure(_ device: AVCaptureDevice) {
        guard let _ = try? device.lockForConfiguration() else { return }
        defer { device.unlockForConfiguration() }
        if device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
        }
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
    }

    /// Moves the *continuous* autofocus point towards a tracked subject.
    ///
    /// The mode deliberately stays `.continuousAutoFocus` (never single-shot
    /// `.autoFocus`): switching modes or re-seeding on every small move made
    /// the lens run a fresh full focus sweep, which is what read as stutter.
    /// Shifts below `minimumShift` are ignored entirely, so a locked,
    /// stationary subject never nudges the lens.
    private func moveFocusPoint(
        _ device: AVCaptureDevice,
        to point: CGPoint,
        minimumShift: CGFloat = 0.03,
        forceContinuous: Bool = false
    ) {
        let p = CGPoint(x: min(max(point.x, 0.02), 0.98), y: min(max(point.y, 0.02), 0.98))
        guard device.isFocusPointOfInterestSupported else { return }
        let current = device.focusPointOfInterest
        let dx = p.x - current.x
        let dy = p.y - current.y
        let shift = (dx * dx + dy * dy).squareRoot()
        let nc = device.isFocusModeSupported(.continuousAutoFocus)
        let needsModeSwitch: Bool
        if forceContinuous {
            needsModeSwitch = nc && device.focusMode != .continuousAutoFocus
        } else {
            needsModeSwitch = nc && device.focusMode != .continuousAutoFocus
                && device.focusMode != .autoFocus
        }
        guard shift >= minimumShift || needsModeSwitch else { return }
        guard let _ = try? device.lockForConfiguration() else { return }
        defer { device.unlockForConfiguration() }
        if shift >= minimumShift {
            device.focusPointOfInterest = p
        }
        if needsModeSwitch {
            device.focusMode = .continuousAutoFocus
        }
    }

    /// True when the iOS 27+ system continuous-AF tracking has acquired the
    /// subject and is following it by itself (so the software loop must not
    /// move the focus point). Runtime selector: the build also targets older
    /// SDKs where the property does not exist.
    private func systemTrackingAcquired(_ device: AVCaptureDevice) -> Bool {
        guard systemTrackingActive,
              device.responds(to: NSSelectorFromString("isContinuousAutoFocusTrackingSubjectAcquired")) else {
            return false
        }
        return (device.value(forKey: "continuousAutoFocusTrackingSubjectAcquired") as? Bool) ?? false
    }

    /// Puts focus back into continuous AF (used when a manual tap window
    /// expires or a subject lock is released).
    private func restoreContinuousFocus(_ device: AVCaptureDevice) {
        guard device.focusMode != .continuousAutoFocus,
              device.isFocusModeSupported(.continuousAutoFocus),
              let _ = try? device.lockForConfiguration() else { return }
        defer { device.unlockForConfiguration() }
        device.focusMode = .continuousAutoFocus
    }

    /// Runs on `sessionQueue` from the (throttled) metadata output delegate.
    /// Picks the highest-priority subject (face > person > cat / dog), locks
    /// the focus point onto it and follows it as it moves.
    private func processMetadata(_ objects: [AVMetadataObject], now: CFAbsoluteTime) {
        // Manual tap-to-focus wins for a few seconds; the lock box hides
        // meanwhile and comes back afterwards if a subject is still there.
        if manualWindowActive {
            if now - lastManualFocusAt < Self.manualFocusWindow {
                pendingSubjectKind = nil
                pendingSubjectHits = 0
                publishSubject(nil)
                return
            }
            // Window over: subject tracking may resume. The device is left on
            // its locked single-shot focus until a subject actually needs
            // following (or the scene changes) — flipping back to continuous
            // AF on a timer made the lens pulse a moment after every tap.
            manualWindowActive = false
        }

        // 1. Group detections by kind, keeping the largest box above a
        //    minimum size (a tiny distant speck is not worth locking onto).
        var bestByKind: [FocusSubject.Kind: CGRect] = [:]
        for object in objects {
            guard let kind = Self.subjectKind(of: object) else { continue }
            let rect = object.bounds
            guard rect.width > 0.02, rect.height > 0.02 else { continue }
            let area = rect.width * rect.height
            let minArea: CGFloat = kind == .face ? 0.0025 : 0.01
            guard area >= minArea else { continue }
            if let existing = bestByKind[kind], existing.width * existing.height >= area { continue }
            bestByKind[kind] = rect
        }

        // 2. Priority: face > person > animal.
        var candidate: (kind: FocusSubject.Kind, rect: CGRect)?
        for kind in [FocusSubject.Kind.face, .person, .animal] {
            if let rect = bestByKind[kind] {
                candidate = (kind, rect)
                break
            }
        }

        guard let candidate else {
            // Nothing seen: keep the lock through brief detector dropouts,
            // then release the box and hand focus back to the centre.
            pendingSubjectKind = nil
            pendingSubjectHits = 0
            if trackedSubjectKind != nil, now - trackedLastSeenAt > Self.subjectDropoutHold {
                // Just drop the lock; leave the focus point where it is and
                // keep continuous AF running, so the lens does not visibly
                // jump to the centre right after the subject leaves.
                clearTrackedSubjectState()
            }
            return
        }

        // 3. Switch locks with just enough hysteresis to stay quick without
        //    flickering: locking from scratch takes the first detection, a
        //    higher-priority subject (a face over a body) needs two
        //    consecutive hits, and a lower-priority one waits until the old
        //    subject has been unseen for 0.30 s. Without this a face detector
        //    missing single frames bounced the focus point between the face
        //    and the body — each bounce was a visible lens twitch.
        if candidate.kind != trackedSubjectKind {
            let rank: (FocusSubject.Kind) -> Int = { kind in
                switch kind {
                case .face: return 0
                case .person: return 1
                case .animal: return 2
                }
            }
            let accepted: Bool
            if trackedSubjectKind == nil {
                accepted = true
            } else if rank(candidate.kind) < rank(trackedSubjectKind!) {
                if pendingSubjectKind == candidate.kind {
                    pendingSubjectHits += 1
                } else {
                    pendingSubjectKind = candidate.kind
                    pendingSubjectHits = 1
                }
                accepted = pendingSubjectHits >= 2
            } else {
                let previousGone = bestByKind[trackedSubjectKind!] == nil
                accepted = previousGone && now - trackedLastSeenAt > 0.30
            }
            guard accepted else {
                if trackedSubjectKind != nil, now - trackedLastSeenAt > Self.subjectDropoutHold {
                    clearTrackedSubjectState()
                }
                return
            }
            pendingSubjectKind = nil
            pendingSubjectHits = 0
            trackedSubjectKind = candidate.kind
            trackedDeviceRect = candidate.rect
            trackedLastSeenAt = now
            lastPOIPushAt = now
            let center = CGPoint(x: candidate.rect.midX, y: candidate.rect.midY)
            lastPushedPOI = center
            if let device = activeDevice {
                // Seed the focus point on the subject only when it is meaningfully
                // away from the current one. No forced mode flip here: switching
                // autoFocus -> continuousAutoFocus on its own (a tap's focus is
                // still locked a moment before) made the lens pulse right after
                // focus had settled. The follow loop takes over continuous AF at
                // the same moment it actually moves the point.
                moveFocusPoint(device, to: center, minimumShift: 0.05)
            }
            publishPreviewSubject(kind: candidate.kind, deviceRect: candidate.rect)
            return
        }

        // 4. Same subject kind: follow it.
        pendingSubjectKind = nil
        pendingSubjectHits = 0
        let smoothed = Self.smoothedRect(previous: trackedDeviceRect, next: candidate.rect)
        trackedDeviceRect = smoothed
        trackedLastSeenAt = now
        publishPreviewSubject(kind: candidate.kind, deviceRect: smoothed)

        // 5. Follow the subject by nudging the continuous focus point. The
        //    update cadence is adaptive: fast motion (a big jump since the
        //    last nudge) gets pushed through quickly so a running child or
        //    pet stays in focus, while a nearly stationary subject is left
        //    alone so the lens never visibly pumps. This still never leaves
        //    continuous AF, so no full focus sweep is triggered.
        guard let device = activeDevice else { return }
        let center = CGPoint(x: smoothed.midX, y: smoothed.midY)
        let dx = center.x - lastPushedPOI.x
        let dy = center.y - lastPushedPOI.y
        let moved = (dx * dx + dy * dy).squareRoot()
        // On iOS 27+ the system tracks the acquired subject itself. Nudging the
        // focus point while it does re-seeds that tracking and makes the lens
        // pulse, so leave it completely alone unless the subject jumped far.
        if systemTrackingAcquired(device) {
            guard moved >= 0.18, now - lastPOIPushAt >= 0.8 else { return }
            lastPOIPushAt = now
            lastPushedPOI = center
            moveFocusPoint(device, to: center, minimumShift: 0.10, forceContinuous: true)
            return
        }
        // Software follow (iOS 17-26, or before the system acquires): a 5%
        // deadband keeps micro-drift off the lens, moderate drift nudges every
        // 0.40 s, and a fast move (>= 8%) every 0.16 s. Every lens move can be
        // seen as a small refocus pulse, so staying put unless the subject
        // really travelled is what keeps the picture calm after focus settles.
        let minInterval: CFAbsoluteTime
        let step: CGFloat
        if moved >= 0.08 {
            step = 0.03
            minInterval = 0.16
        } else if moved >= 0.05 {
            step = 0.05
            minInterval = 0.40
        } else {
            return
        }
        if now - lastPOIPushAt >= minInterval {
            lastPOIPushAt = now
            lastPushedPOI = center
            moveFocusPoint(device, to: center, minimumShift: step, forceContinuous: true)
        }
    }

    private static func smoothedRect(previous: CGRect?, next: CGRect) -> CGRect {
        guard let previous else { return next }
        // Exponential smoothing keeps the box and focus point from jittering
        // on detection noise while still tracking a moving subject quickly.
        let a: CGFloat = 0.7
        return CGRect(
            x: previous.minX + (next.minX - previous.minX) * a,
            y: previous.minY + (next.minY - previous.minY) * a,
            width: previous.width + (next.width - previous.width) * a,
            height: previous.height + (next.height - previous.height) * a
        )
    }

    private func publishPreviewSubject(kind: FocusSubject.Kind, deviceRect: CGRect) {
        let front = activeDevice?.position == .front
        let rect = Self.previewRect(fromDeviceRect: deviceRect, front: front)
        publishSubject(FocusSubject(kind: kind, rect: rect))
    }

    private func publishSubject(_ subject: FocusSubject?) {
        if let last = lastPublishedSubject, let subject,
           last.kind == subject.kind,
           abs(last.rect.minX - subject.rect.minX) < 0.004,
           abs(last.rect.minY - subject.rect.minY) < 0.004,
           abs(last.rect.width - subject.rect.width) < 0.004,
           abs(last.rect.height - subject.rect.height) < 0.004 {
            return
        }
        if lastPublishedSubject == subject { return }
        // Movement-only updates are capped at ~20 Hz; appearance, disappearance
        // and kind changes go out immediately.
        let now = CFAbsoluteTimeGetCurrent()
        if let last = lastPublishedSubject, let subject, last.kind == subject.kind,
           now - lastSubjectPublishAt < 0.05 {
            return
        }
        lastPublishedSubject = subject
        lastSubjectPublishAt = now
        DispatchQueue.main.async { [weak self] in
            self?.focusReadout.subject = subject
        }
    }

    /// Clears the subject lock, readout and manual-focus override. Runs on
    /// `sessionQueue` (or before the queue is needed, e.g. from `stop()`).
    private func clearTrackedSubjectState() {
        trackedSubjectKind = nil
        trackedDeviceRect = nil
        pendingSubjectKind = nil
        pendingSubjectHits = 0
        lastManualFocusAt = 0
        manualWindowActive = false
        lastPushedPOI = CGPoint(x: 0.5, y: 0.5)
        publishSubject(nil)
    }

    // MARK: - Flash

    func cycleFlash() {
        publish { self.flashSetting = self.flashSetting.next }
        Haptics.selection()
    }

    /// Maps the viewfinder flash choice onto a capture request. ProRAW honours
    /// the flash as well (the pipeline fuses the flash-lit frame into the DNG),
    /// so RAW and standard requests share the same mapping. `flashMode` is only
    /// set to modes the active device actually offers, because the photo output
    /// validates it and raises an exception on unsupported values.
    private func applyFlash(_ flash: FlashSetting, to settings: AVCapturePhotoSettings) {
        guard let device = activeDevice, device.hasFlash else { return }
        switch flash {
        case .off:
            settings.flashMode = .off
        case .auto:
            settings.flashMode = device.isFlashModeSupported(.auto) ? .auto : .off
        case .on:
            if device.isFlashModeSupported(.on) {
                settings.flashMode = .on
            } else if device.isFlashModeSupported(.auto) {
                settings.flashMode = .auto
            }
        }
    }

    // MARK: - Preview sync

    /// Pushes the active look into the frame store so the next preview draw uses it.
    func syncPreview(settings: LookSettings, cubes: ResolvedCubes) {
        previewStore.update(settings: settings, cubes: cubes)
    }

    // MARK: - Capture

    /// Captures a photo with the look that is active right now. When `request.preferRAW`
    /// is set and the current lens supports Apple ProRAW, the shutter writes a lossless
    /// ProRAW DNG; otherwise it falls back to a standard HEIC / JPEG capture. The
    /// captured data is then developed at full resolution in the background,
    /// saved to Photos and published into the in-app roll (`roll`).
    func capturePhoto(_ request: CaptureRequest) {
        guard status == .running, !isCapturing else { return }
        publish { self.isCapturing = true; self.errorMessage = nil }
        Haptics.impact(.medium)

        let flash = flashSetting
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.session.isRunning else {
                self.publish {
                    self.isCapturing = false
                    self.errorMessage = L("相机尚未就绪，请稍候再试。", "The camera is not ready yet. Please try again.")
                }
                return
            }

            let photoSettings: AVCapturePhotoSettings
            let spec = self.captureSpec()
            var capturesRAW = false
            if request.preferRAW, let rawFormat = self.proRAWFormat() {
                capturesRAW = true
                // ProRAW-only capture: one lossless DNG asset per shot. 48 MP
                // on the 48 MP main camera (48 MP mode): a single frame, so
                // `.balanced` delivers it without the slow quality path.
                photoSettings = AVCapturePhotoSettings(rawPixelFormatType: rawFormat)
                // A ProRAW frame lit by the flash is fused in the 12 MP path
                // (the system Camera also stores flash ProRAW at 12 MP), so a
                // forced flash asks for the 12 MP bucket up front. Auto keeps
                // the full-size request: the pipeline drops to 12 MP only if
                // it decides to fire.
                let bucket = flash == .on
                    ? spec.rawFlash
                    : self.bucket(for: request.targetMegapixels, spec: spec, raw: true)
                let dims = self.usableDimension(bucket)
                if let dims { photoSettings.maxPhotoDimensions = dims }
                photoSettings.photoQualityPrioritization = dims.map {
                    Self.prioritization(for: $0, raw: true)
                } ?? .quality
                self.applyFlash(flash, to: photoSettings)
            } else {
                let wantsHEVC = request.outputFormat == .heic && self.photoOutput.availablePhotoCodecTypes.contains(.hevc)
                let codec: AVVideoCodecType = wantsHEVC ? .hevc : .jpeg
                photoSettings = AVCapturePhotoSettings(format: [AVVideoCodecKey: codec])
                // 24 MP standard stills: the largest bucket up to 24 MP, from
                // the quality-prioritized multi-frame fused pipeline (the 48 MP
                // bucket is reserved for ProRAW).
                let bucket = self.bucket(for: request.targetMegapixels, spec: spec, raw: false)
                let dims = self.usableDimension(bucket)
                if let dims { photoSettings.maxPhotoDimensions = dims }
                photoSettings.photoQualityPrioritization = dims.map {
                    Self.prioritization(for: $0, raw: false)
                } ?? .quality
                self.applyFlash(flash, to: photoSettings)
            }

            let settingsID = photoSettings.uniqueID
            let processor = PhotoCaptureProcessor(
                onCaptureStage: { [weak self] in
                    guard let self else { return }
                    // The exposure is taken: re-arm the shutter right away.
                    // Responsive capture lets the next photo start while this
                    // one is still being processed.
                    self.publish { self.isCapturing = false }
                },
                completion: { [weak self] result in
                guard let self else { return }
                self.sessionQueue.async {
                    self.processors.removeValue(forKey: settingsID)
                }
                switch result {
                case .success(let data):
                    // The sensor has delivered the frame: free the shutter now,
                    // add a "正在冲洗" entry to the roll and develop in the
                    // background. Holding `isCapturing` through RAW decode +
                    // film render + Photos save kept the shutter locked for
                    // seconds after every shot.
                    let rollID = UUID()
                    self.publish {
                        self.isCapturing = false
                        self.roll.insert(RollItem(id: rollID), at: 0)
                    }
                    self.developCapture(capture: data, request: request, rollID: rollID)
                case .failure(let error):
                    self.publish {
                        self.isCapturing = false
                        self.errorMessage = L("拍照失败：\(error.localizedDescription)",
                                              "Capture failed: \(error.localizedDescription)")
                    }
                }
                }
            )
            self.processors[settingsID] = processor
            self.preparePhotoConnection(forRaw: capturesRAW)
            // Give an in-flight autofocus sweep a short moment to settle so
            // the shutter does not expose while the lens is still hunting —
            // asynchronously, so the session queue keeps serving other work.
            self.captureWhenFocusSettled(
                photoSettings,
                processor: processor,
                deadline: CFAbsoluteTimeGetCurrent() + 0.3
            )
        }
    }

    /// Fires the capture once an in-flight autofocus sweep has settled.
    /// Re-checks every 40 ms instead of sleeping on the session queue, and
    /// gives up after the deadline so a hunting lens can never stall capture.
    private func captureWhenFocusSettled(
        _ photoSettings: AVCapturePhotoSettings,
        processor: PhotoCaptureProcessor,
        deadline: CFAbsoluteTime
    ) {
        guard session.isRunning else {
            processors.removeValue(forKey: photoSettings.uniqueID)
            publish { self.isCapturing = false }
            return
        }
        if activeDevice?.isAdjustingFocus == true, CFAbsoluteTimeGetCurrent() < deadline {
            sessionQueue.asyncAfter(deadline: .now() + 0.04) { [weak self] in
                self?.captureWhenFocusSettled(photoSettings, processor: processor, deadline: deadline)
            }
            return
        }
        photoOutput.capturePhoto(with: photoSettings, delegate: processor)
    }

    // MARK: - Capture speed

    /// Quality-vs-speed for one requested still size (WWDC 2026 "Implement
    /// high resolution photo capture"):
    ///
    /// - 12 MP is available at every level → `.speed` for standard captures,
    ///   `.balanced` for ProRAW (still fast, no fusion delay);
    /// - 24 MP (and 18 MP) are multi-frame fused → `.quality` is the only
    ///   level that delivers them;
    /// - 48 MP is a single frame → `.balanced` delivers it without the slow
    ///   quality path.
    private static func prioritization(
        for dims: CMVideoDimensions,
        raw: Bool
    ) -> AVCapturePhotoOutput.QualityPrioritization {
        let pixels = pixelCount(dims)
        if pixels > 30_000_000 { return .balanced }   // 48 MP single frame
        if pixels > 13_000_000 { return .quality }     // 24 MP fused
        return raw ? .balanced : .speed                // 12 MP
    }

    /// Preallocates the high-resolution pipeline for the shape of the next
    /// shot (dimensions + quality prioritization), so the shutter press after a
    /// mode / resolution change is fast instead of paying resource allocation
    /// during capture ("Prepare resources before high-resolution capture").
    func preparePhotoCapture(preferRAW: Bool, targetMegapixels: Int) {
        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured else { return }
            let spec = self.captureSpec()
            let rawFormat = self.proRAWFormat()
            let raw = preferRAW && rawFormat != nil
            let bucket = self.bucket(for: targetMegapixels, spec: spec, raw: raw)
            guard let dims = self.usableDimension(bucket) else { return }
            let prepared: AVCapturePhotoSettings
            if raw, let rawFormat {
                prepared = AVCapturePhotoSettings(rawPixelFormatType: rawFormat)
            } else {
                prepared = AVCapturePhotoSettings()
            }
            prepared.maxPhotoDimensions = dims
            prepared.photoQualityPrioritization = Self.prioritization(for: dims, raw: raw)
            self.photoOutput.setPreparedPhotoSettingsArray([prepared], completionHandler: nil)
        }
    }

    /// Queues one development job behind the previous one and returns at once.
    ///
    /// Development is the slow half of a shot (48 MP ProRAW decode, full-size
    /// film render, encode, Photos save) and used to hold the shutter locked
    /// until the very end. Now the chain runs in the background, one frame at
    /// a time so overlapping full-resolution pipelines can't exhaust memory,
    /// and publishes the review / thumbnail in capture order as each frame
    /// finishes.
    private func enqueueDevelop(
        id: UUID,
        _ work: @escaping () async -> Result<CaptureProcessor.Outcome, Error>
    ) {
        let enqueue = { [weak self] in
            guard let self else { return }
            self.developPending += 1
            self.isDeveloping = true
            let previous = self.developTail
            self.developTail = Task { [weak self] in
                _ = await previous?.value
                let outcome = await work()
                await MainActor.run { [weak self] in
                    self?.completeDevelop(outcome, id: id)
                }
            }
        }
        if Thread.isMainThread {
            enqueue()
        } else {
            DispatchQueue.main.async(execute: enqueue)
        }
    }

    /// Main thread: publishes a finished frame into its roll entry and clears
    /// `isDeveloping` once the chain has drained.
    private func completeDevelop(_ outcome: Result<CaptureProcessor.Outcome, Error>, id: UUID) {
        developPending = max(0, developPending - 1)
        if developPending == 0 { isDeveloping = false }
        let index = roll.firstIndex(where: { $0.id == id })
        switch outcome {
        case .success(let developed):
            if let index {
                roll[index].phase = .ready
                roll[index].thumbnail = nil
                roll[index].assetIdentifier = developed.assetIdentifier
                if developed.assetIdentifier == nil {
                    // Photos returned no placeholder: keep the render in memory
                    // so the entry can still be viewed this session.
                    roll[index].reviewImage = developed.review
                }
                roll[index].savedOriginal = developed.savedOriginal
                roll[index].usedRAW = developed.usedRAW
            } else {
                // Entry was pruned while developing (only possible when the
                // roll cap was exceeded): re-insert the finished render.
                var item = RollItem(id: id)
                item.phase = .ready
                item.assetIdentifier = developed.assetIdentifier
                item.reviewImage = developed.assetIdentifier == nil ? developed.review : nil
                item.savedOriginal = developed.savedOriginal
                item.usedRAW = developed.usedRAW
                roll.insert(item, at: 0)
            }
            persistRoll()
            Haptics.notify(.success)
        case .failure(let error):
            if let index { roll[index].phase = .failed }
            errorMessage = error.localizedDescription
            Haptics.notify(.error)
        }
    }

    private func developCapture(capture: CapturedPhotoData, request: CaptureRequest, rollID: UUID) {
        enqueueDevelop(id: rollID) {
            await CaptureProcessor.develop(
                capture: capture,
                settings: request.settings,
                cubes: request.cubes,
                exportFormat: request.outputFormat,
                quality: request.outputQuality,
                keepOriginal: request.keepOriginal,
                rollID: rollID,
                filmEdge: request.filmEdge
            )
        }
    }

    // MARK: - Roll

    /// Drops roll entries whose Photos asset the user deleted from the Photos
    /// app. The Photos library is the source of truth: if the image is gone
    /// there, the roll treats it as deleted too. Nothing is ever deleted from
    /// Photos here.
    func pruneDeletedRollAssets() {
        guard RollArchive.canReadLibrary else { return }
        let ids = roll.compactMap { $0.assetIdentifier }
        guard !ids.isEmpty else { return }
        let alive = RollArchive.aliveAssetIDs(ids)
        let missing = Set(ids).subtracting(alive)
        guard !missing.isEmpty else { return }
        roll.removeAll { item in
            guard let id = item.assetIdentifier else { return false }
            return missing.contains(id)
        }
        persistRoll()
    }

    /// Loads archived roll entries (newest first). New entries reference their
    /// film render asset in the Photos library by `localIdentifier`; entries
    /// whose Photos asset no longer exists are dropped. Legacy entries from
    /// builds ≤ v1.0.30 keep working from their sandbox file.
    private func loadRollFromArchive() {
        let entries = RollArchive.loadIndex()
        let status = PhotoExporter.authorizationStatus()
        let canValidate = status == .authorized || status == .limited
        let assetIDs = entries.compactMap { $0.assetIdentifier }
        let alive = canValidate ? RollArchive.aliveAssetIDs(assetIDs) : Set(assetIDs)
        var dropped = false
        let loaded = entries.compactMap { entry -> RollItem? in
            if let assetID = entry.assetIdentifier {
                if canValidate, !alive.contains(assetID) {
                    // Deleted in the Photos app — forget the entry as well.
                    dropped = true
                    return nil
                }
                var item = RollItem(id: entry.id, createdAt: entry.createdAt)
                item.phase = .ready
                item.assetIdentifier = assetID
                item.savedOriginal = entry.savedOriginal
                item.usedRAW = entry.usedRAW
                return item
            }
            // Legacy entry: sandbox file written by builds ≤ v1.0.30.
            guard let fileURL = RollArchive.fileURL(for: entry.id) else {
                dropped = true
                return nil
            }
            if let legacy = RollArchive.legacyThumbnailURL(for: entry.id) {
                try? FileManager.default.removeItem(at: legacy)
            }
            var item = RollItem(id: entry.id, createdAt: entry.createdAt)
            item.phase = .ready
            item.reviewURL = fileURL
            item.savedOriginal = entry.savedOriginal
            item.usedRAW = entry.usedRAW
            return item
        }
        roll = loaded.sorted { $0.createdAt > $1.createdAt }
        if dropped { persistRoll() }
    }

    /// Rewrites the roll index from the finished entries, enforcing the
    /// history cap. Entries dropping off the tail only lose their index entry
    /// (and any legacy sandbox file); the Photos assets are never touched.
    private func persistRoll() {
        let finished = roll.filter { $0.phase == .ready && ($0.assetIdentifier != nil || $0.reviewURL != nil) }
        let kept = Array(finished.prefix(RollArchive.maxEntries))
        let dropped = finished.dropFirst(RollArchive.maxEntries)
        for item in dropped where item.assetIdentifier == nil {
            RollArchive.deleteLegacyFiles(id: item.id)
        }
        if !dropped.isEmpty {
            let droppedIDs = Set(dropped.map(\.id))
            roll.removeAll { droppedIDs.contains($0.id) }
        }
        let entries = kept.map {
            RollArchive.Entry(
                id: $0.id,
                createdAt: $0.createdAt,
                savedOriginal: $0.savedOriginal,
                usedRAW: $0.usedRAW,
                assetIdentifier: $0.assetIdentifier
            )
        }
        RollArchive.saveIndex(entries)
    }

    // MARK: - Photos library changes

    /// Watches the Photos library: deleting a film render in the Photos app
    /// removes its roll entry; edits do not change the roll. Only identifiers
    /// are forgotten — the Photos library itself is never modified.
    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in
            self?.pruneDeletedRollAssets()
        }
    }

    // MARK: - Session notifications

    private func observeSession() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            self?.status = .interrupted
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.session.isRunning {
                self.status = .running
            } else {
                self.prepareAndRun()
            }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            let message = error?.localizedDescription ?? L("相机运行时出错。", "A camera runtime error occurred.")
            self?.status = .unavailable(message)
        })
    }

    // MARK: - Helpers

    private func publish(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}

enum CameraError: LocalizedError {
    case noCamera
    case configurationFailed
    case cannotUseLens

    var errorDescription: String? {
        switch self {
        case .noCamera:
            return L("此设备没有可用的摄像头（模拟器不支持相机）。", "No camera is available on this device (the Simulator has no camera).")
        case .configurationFailed:
            return L("无法配置相机会话。", "The capture session could not be configured.")
        case .cannotUseLens:
            return L("无法启用所选镜头。", "The selected lens could not be activated.")
        }
    }
}

// MARK: - Native subject metadata

extension CameraModel: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        // Detectors fire at the capture frame rate (30–60 fps). Queueing one
        // task per frame kept the camera's session queue saturated, making
        // zoom, focus and shutter requests feel sluggish; ~14 Hz is plenty
        // for a smooth lock box and leaves the queue free.
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastMetadataDispatchAt >= 0.05 else { return }
        lastMetadataDispatchAt = now
        sessionQueue.async { [weak self] in
            self?.processMetadata(metadataObjects, now: now)
        }
    }
}
