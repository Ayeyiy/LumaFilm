import AVFoundation
import CoreImage
import Foundation
import UIKit

/// Errors surfaced while developing a capture.
enum CaptureError: LocalizedError {
    case noImageData
    case decodeFailed
    case renderFailed
    case encodeFailed
    case hdrUnsupported
    case hdrFailed

    var errorDescription: String? {
        switch self {
        case .noImageData:
            return L("相机没有返回照片数据。", "The camera returned no photo data.")
        case .decodeFailed:
            return L("无法解码拍摄的照片（ProRAW DNG 需要 iPhone 12 Pro 及后续 Pro 机型）。",
                     "The captured photo could not be decoded (ProRAW DNG requires an iPhone 12 Pro or later Pro model).")
        case .renderFailed:
            return L("胶片渲染失败，请重试。", "Film rendering failed. Please try again.")
        case .encodeFailed:
            return L("照片编码失败。", "The photo could not be encoded.")
        case .hdrUnsupported:
            return L("此设备或镜头不支持多帧 HDR 包围拍摄。", "This device or lens can't shoot a multi-frame HDR bracket.")
        case .hdrFailed:
            return L("HDR 合成失败，请重试。", "HDR fusion failed. Please try again.")
        }
    }
}

/// Everything that defines one shutter press: the look captured at that moment
/// plus the output / RAW preferences.
struct CaptureRequest {
    let settings: LookSettings
    let cubes: ResolvedCubes
    /// Format of the film-rendered photo written to Photos.
    let outputFormat: ExportFormat
    /// Encoder quality for the film-rendered photo (1.0 for the default JPEG).
    let outputQuality: Double
    /// Shoot Apple ProRAW DNG when the current lens supports it.
    let preferRAW: Bool
    /// Resolution the viewfinder asked for, in megapixels (12 / 24 / 48);
    /// 0 means the largest bucket of the active path. Ignored when the lens or
    /// format has no matching bucket (falls back to its default).
    let targetMegapixels: Int
    /// Also save the untouched capture (ProRAW DNG, or the camera's own HEIC / JPEG).
    let keepOriginal: Bool
    /// Shoot an in-app HDR: a three-frame exposure bracket (-2 / 0 / +2 EV)
    /// fused into one image, then developed with the active film look. HDR
    /// always uses the standard (HEIC / JPEG) path, never ProRAW.
    let useHDR: Bool
    /// Optional film-edge treatment applied to the finished film render (the
    /// render is placed on a stylised film strip). nil = no edge.
    let filmEdge: FilmEdgeSettings?
}

/// Raw and/or processed payload collected for one capture request.
struct CapturedPhotoData {
    let rawData: Data?
    let processedData: Data?

    var isRAW: Bool { rawData != nil }
    /// ProRAW DNG takes precedence over the processed fallback.
    var primaryData: Data? { rawData ?? processedData }
}

/// Receives video frames on `CameraModel.videoQueue` and stores the newest one.
final class FrameRelay: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let store: PreviewFrameStore

    init(store: PreviewFrameStore) {
        self.store = store
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        store.submit(buffer)
    }
}

/// One-shot delegate for `AVCapturePhotoOutput.capturePhoto(with:delegate:)`.
///
/// A capture with a RAW format invokes `didFinishProcessingPhoto` once per
/// requested representation (ProRAW DNG, or DNG + processed), so the payload is
/// collected there and delivered from `didFinishCaptureFor`, which the photo
/// output calls last for every capture request.
final class PhotoCaptureProcessor: NSObject, AVCapturePhotoCaptureDelegate {
    private let onCaptureStage: (() -> Void)?
    private let completion: (Result<CapturedPhotoData, Error>) -> Void
    private var rawData: Data?
    private var processedData: Data?
    private var processingError: Error?
    private var hasCompleted = false

    init(
        onCaptureStage: (() -> Void)? = nil,
        completion: @escaping (Result<CapturedPhotoData, Error>) -> Void
    ) {
        self.onCaptureStage = onCaptureStage
        self.completion = completion
    }

    /// Fired as soon as the exposure has been taken — before the post-shot
    /// processing finishes. The shutter button uses it to re-arm immediately
    /// (AVFoundation's responsive capture overlaps the next exposure with this
    /// shot's processing).
    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings
    ) {
        onCaptureStage?()
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        if let error {
            if processingError == nil { processingError = error }
            return
        }
        guard let data = photo.fileDataRepresentation() else { return }
        if photo.isRawPhoto {
            rawData = data
        } else {
            processedData = data
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        guard !hasCompleted else { return }
        hasCompleted = true
        if let error {
            completion(.failure(error))
            return
        }
        if let processingError {
            completion(.failure(processingError))
            return
        }
        guard rawData != nil || processedData != nil else {
            completion(.failure(CaptureError.noImageData))
            return
        }
        completion(.success(CapturedPhotoData(rawData: rawData, processedData: processedData)))
    }
}

/// One-shot delegate for a bracketed (`AVCapturePhotoBracketSettings`) capture.
///
/// The photo output calls `didFinishProcessingPhoto` once per exposure in the
/// bracket (three times for the HDR bracket); frames are collected here and
/// handed back from `didFinishCaptureFor`, which the photo output calls last.
final class BracketCaptureProcessor: NSObject, AVCapturePhotoCaptureDelegate {
    private let expectedCount: Int
    private let completion: (Result<[Data], Error>) -> Void
    private var frames: [Data] = []
    private var processingError: Error?
    private var hasCompleted = false

    init(expectedCount: Int, completion: @escaping (Result<[Data], Error>) -> Void) {
        self.expectedCount = expectedCount
        self.completion = completion
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        if let error {
            if processingError == nil { processingError = error }
            return
        }
        guard let data = photo.fileDataRepresentation() else { return }
        frames.append(data)
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        guard !hasCompleted else { return }
        hasCompleted = true
        if let error {
            completion(.failure(error))
            return
        }
        if let processingError {
            completion(.failure(processingError))
            return
        }
        guard frames.count >= expectedCount else {
            completion(.failure(CaptureError.noImageData))
            return
        }
        completion(.success(frames))
    }
}

/// Turns freshly captured camera data into a finished film-rendered photo:
/// decode (CIRAWFilter for ProRAW DNG, ImageIO for HEIC / JPEG) → full-resolution
/// pipeline → encode → save to Photos (optionally keeping the untouched capture
/// alongside), plus a review image for the viewfinder thumbnail.
enum CaptureProcessor {
    struct Outcome {
        let review: UIImage
        let thumbnail: UIImage
        let savedOriginal: Bool
        let usedRAW: Bool
        /// True when the image was fused from an exposure bracket (in-app HDR).
        let usedHDR: Bool
        let pixelWidth: Int
        let pixelHeight: Int
        /// Review-sized render archived for the in-app roll (`nil` when the
        /// archive write failed; the render is then kept in memory instead).
        let reviewURL: URL?
    }

    static func develop(
        capture: CapturedPhotoData,
        settings: LookSettings,
        cubes: ResolvedCubes,
        exportFormat: ExportFormat,
        quality: Double,
        keepOriginal: Bool,
        rollID: UUID,
        filmEdge: FilmEdgeSettings?
    ) async -> Result<Outcome, Error> {
        guard let primary = capture.primaryData, let source = RenderService.decode(data: primary) else {
            return .failure(CaptureError.decodeFailed)
        }
        guard let rendered = await RenderService.shared.photo(source, settings: settings, cubes: cubes, maxDimension: nil) else {
            return .failure(CaptureError.renderFailed)
        }
        // Optional film-edge strip (composed after the film pipeline, so the
        // rebate / perforations / edge print are never film-graded).
        let outputImage = applyingFilmEdge(rendered.image, filmEdge)
        guard let outputCG = outputImage.cgImage,
              let encoded = PhotoExporter.encode(outputCG, format: exportFormat, quality: quality) else {
            return .failure(CaptureError.encodeFailed)
        }

        // Review image for the thumbnail button / quick look. Downsample the
        // finished render rather than decoding and rendering the (48 MP)
        // ProRAW a second time — that doubled RAW decode time and memory.
        let review = downsample(outputImage, maxDimension: 1600)
        let thumbnail = makeSquareThumbnail(from: review, side: 150)

        // Archive a review-sized JPEG + full-frame preview into the in-app
        // roll (film renders only — the untouched original goes to Photos alone).
        let archived = RollArchive.write(review: review, id: rollID)

        do {
            // ProRAW: the untouched lossless DNG. Standard: the camera's own
            // HEIC / JPEG. Film render + original go into ONE Photos change
            // block, so saving is a single library commit instead of two
            // sequential ones.
            let original: Data? = keepOriginal ? (capture.rawData ?? capture.processedData ?? primary) : nil
            try await PhotoExporter.savePairToPhotoLibrary(
                film: encoded,
                format: exportFormat,
                original: original,
                originalUTI: original.flatMap { PhotoExporter.imageUTI(of: $0) }
            )
            return .success(Outcome(
                review: review,
                thumbnail: thumbnail,
                savedOriginal: original != nil,
                usedRAW: capture.isRAW,
                usedHDR: false,
                pixelWidth: outputCG.width,
                pixelHeight: outputCG.height,
                reviewURL: archived?.review
            ))
        } catch {
            return .failure(error)
        }
    }

    /// Develops an in-app HDR capture: fuses the three-frame bracket into one
    /// HDR frame, then runs the regular full-resolution film pipeline on it.
    /// When `keepOriginal` is on, the untouched base (0 EV) frame is saved next
    /// to the film render — the bracket as a whole is an intermediate.
    static func developBracket(
        frames: [Data],
        settings: LookSettings,
        cubes: ResolvedCubes,
        exportFormat: ExportFormat,
        quality: Double,
        keepOriginal: Bool,
        rollID: UUID,
        filmEdge: FilmEdgeSettings?
    ) async -> Result<Outcome, Error> {
        guard let merged = await RenderService.shared.fuseHDR(frames) else {
            return .failure(CaptureError.hdrFailed)
        }
        guard let rendered = await RenderService.shared.photo(
            merged.image,
            settings: settings,
            cubes: cubes,
            maxDimension: nil
        ) else {
            return .failure(CaptureError.renderFailed)
        }
        let outputImage = applyingFilmEdge(rendered.image, filmEdge)
        guard let outputCG = outputImage.cgImage,
              let encoded = PhotoExporter.encode(outputCG, format: exportFormat, quality: quality) else {
            return .failure(CaptureError.encodeFailed)
        }

        let review = downsample(outputImage, maxDimension: 1600)
        let thumbnail = makeSquareThumbnail(from: review, side: 150)
        let baseFrame: Data? = (keepOriginal && merged.baseFrameIndex < frames.count)
            ? frames[merged.baseFrameIndex]
            : nil
        let archived = RollArchive.write(review: review, id: rollID)

        do {
            // Film render + untouched 0 EV base frame in one Photos commit.
            try await PhotoExporter.savePairToPhotoLibrary(
                film: encoded,
                format: exportFormat,
                original: baseFrame,
                originalUTI: baseFrame.flatMap { PhotoExporter.imageUTI(of: $0) }
            )
            return .success(Outcome(
                review: review,
                thumbnail: thumbnail,
                savedOriginal: baseFrame != nil,
                usedRAW: false,
                usedHDR: true,
                pixelWidth: outputCG.width,
                pixelHeight: outputCG.height,
                reviewURL: archived?.review
            ))
        } catch {
            return .failure(error)
        }
    }

    /// Applies the film-edge strip when enabled; returns the untouched render
    /// otherwise (or when composition is impossible).
    private static func applyingFilmEdge(_ image: UIImage, _ edge: FilmEdgeSettings?) -> UIImage {
        guard let edge, edge.enabled, let composed = FilmEdgeComposer.compose(image, settings: edge) else {
            return image
        }
        return composed
    }

    /// Downscales a freshly rendered photo so its long edge is at most
    /// `maxDimension`, keeping the aspect ratio. Used for the on-screen review.
    static func downsample(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// Aspect-fills `image` into a square thumbnail.
    static func makeSquareThumbnail(from image: UIImage, side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { _ in
            let size = image.size
            guard size.width > 0, size.height > 0 else { return }
            let scale = max(side / size.width, side / size.height)
            let width = size.width * scale
            let height = size.height * scale
            image.draw(in: CGRect(x: (side - width) / 2, y: (side - height) / 2, width: width, height: height))
        }
    }
}
