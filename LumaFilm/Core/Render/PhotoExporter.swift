import CoreImage
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// Encodes rendered images and writes them to the system photo library.
enum PhotoExporter {
    enum ExportError: LocalizedError {
        case encodeFailed
        case permissionDenied
        case saveFailed(String)
        case renderFailed

        var errorDescription: String? {
            switch self {
            case .encodeFailed:
                return L("图片编码失败。", "The image could not be encoded.")
            case .permissionDenied:
                return L("没有访问相册的权限，请在系统设置中允许 LumaFilm 访问照片。",
                         "No permission to access Photos. Allow LumaFilm to access Photos in Settings.")
            case .saveFailed(let message):
                return L("保存到相册失败：\(message)", "Saving to Photos failed: \(message)")
            case .renderFailed:
                return L("渲染失败，请尝试较小的导出尺寸。", "Rendering failed. Try a smaller export size.")
            }
        }
    }

    /// Encodes a `CGImage` as JPEG, HEIC or PNG.
    static func encode(_ cgImage: CGImage, format: ExportFormat, quality: Double = 0.95) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData,
            format.utType.identifier as CFString,
            1,
            nil
        ) else { return nil }

        var properties: [CFString: Any] = [:]
        if format.supportsQuality {
            properties[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0), 1)
        }
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// Photo library access level LumaFilm uses. The darkroom reads the library
    /// and every save path writes to it, so the app declares read-write access:
    /// per Apple's guidance an app that reads and writes only declares
    /// `NSPhotoLibraryUsageDescription` and requests `.readWrite` (declaring the
    /// add-only key alongside it leaves the system showing "Add Photos Only").
    static func authorizationStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    /// Prompts for full access the first time and reports the resulting status.
    @discardableResult
    static func requestAccess() async -> PHAuthorizationStatus {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        return status
    }

    private static func ensureAuthorized() async throws {
        let status = await requestAccess()
        guard status == .authorized || status == .limited else {
            throw ExportError.permissionDenied
        }
    }

    /// Requests access and stores one photo resource.
    static func saveToPhotoLibrary(data: Data, format: ExportFormat, creationDate: Date = Date()) async throws {
        try await saveToPhotoLibrary(data: data, uniformTypeIdentifier: format.utType.identifier, creationDate: creationDate)
    }

    /// Saves the film render and, when present, the untouched original in a
    /// single Photos change block. Two sequential `performChanges` calls each
    /// wait for the library to commit (for a 48 MP DNG that's the slowest part
    /// of saving); one block commits both assets together.
    ///
    /// Returns the **film render's** `localIdentifier` in the Photos library
    /// (the untouched original, when saved, is a separate asset and is never
    /// referenced by the roll). The in-app roll reads that asset straight from
    /// Photos; `nil` only if Photos did not hand back a placeholder.
    @discardableResult
    static func savePairToPhotoLibrary(
        film: Data,
        format: ExportFormat,
        original: Data?,
        originalUTI: String?,
        creationDate: Date = Date()
    ) async throws -> String? {
        try await ensureAuthorized()
        var filmPlaceholder: PHObjectPlaceholder?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let renderRequest = PHAssetCreationRequest.forAsset()
                renderRequest.creationDate = creationDate
                let renderOptions = PHAssetResourceCreationOptions()
                renderOptions.uniformTypeIdentifier = format.utType.identifier
                renderRequest.addResource(with: .photo, data: film, options: renderOptions)
                filmPlaceholder = renderRequest.placeholderForCreatedAsset

                if let original {
                    let originalRequest = PHAssetCreationRequest.forAsset()
                    originalRequest.creationDate = creationDate
                    let options = PHAssetResourceCreationOptions()
                    if let originalUTI { options.uniformTypeIdentifier = originalUTI }
                    originalRequest.addResource(with: .photo, data: original, options: options)
                }
            }
        } catch {
            throw ExportError.saveFailed(error.localizedDescription)
        }
        return filmPlaceholder?.localIdentifier
    }

    /// Lower-level variant used when saving an untouched original capture whose
    /// UTI is detected from the file data itself.
    static func saveToPhotoLibrary(data: Data, uniformTypeIdentifier: String?, creationDate: Date = Date()) async throws {
        try await ensureAuthorized()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = creationDate
                let options = PHAssetResourceCreationOptions()
                if let uniformTypeIdentifier {
                    options.uniformTypeIdentifier = uniformTypeIdentifier
                }
                request.addResource(with: .photo, data: data, options: options)
            }
        } catch {
            throw ExportError.saveFailed(error.localizedDescription)
        }
    }

    /// Saves a file that already exists on disk without loading it into memory
    /// again. Used by the darkroom export to write the original ProRAW / RAW DNG
    /// to Photos byte-for-byte.
    static func saveFileToPhotoLibrary(url: URL, uniformTypeIdentifier: String?, creationDate: Date = Date()) async throws {
        try await ensureAuthorized()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = creationDate
                let options = PHAssetResourceCreationOptions()
                if let uniformTypeIdentifier {
                    options.uniformTypeIdentifier = uniformTypeIdentifier
                }
                request.addResource(with: .photo, fileURL: url, options: options)
            }
        } catch {
            throw ExportError.saveFailed(error.localizedDescription)
        }
    }

    /// Detects the image UTI of encoded data (e.g. "public.heic", "public.jpeg").
    static func imageUTI(of data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceGetType(source) as String?
    }

    /// Renders + encodes + saves in one step. Used by the editor's export sheet
    /// and by the camera when developing a capture.
    static func renderEncodeAndSave(
        source: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        format: ExportFormat,
        quality: Double,
        maxDimension: CGFloat?,
        creationDate: Date = Date()
    ) async throws -> RenderedPhoto {
        guard let photo = await RenderService.shared.photo(source, settings: settings, cubes: cubes, maxDimension: maxDimension) else {
            throw ExportError.renderFailed
        }
        guard let data = encode(photo.cgImage, format: format, quality: quality) else {
            throw ExportError.encodeFailed
        }
        try await saveToPhotoLibrary(data: data, format: format, creationDate: creationDate)
        return photo
    }
}
