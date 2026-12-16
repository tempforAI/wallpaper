import Photos
import WallpaperKit

enum PhotoLibraryError: Error, LocalizedError {
    case denied
    case missingFile

    var errorDescription: String? {
        switch self {
        case .denied: return String(localized: "没有相册写入权限，请在 设置 › 隐私与安全性 › 照片 中允许“添加照片”")
        case .missingFile: return String(localized: "文件不存在，请重新下载")
        }
    }
}

/// Saves into Photos using add-only access.
enum PhotoLibrarySaver {
    static func ensureAddAccess() async throws {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let status: PHAuthorizationStatus
        if current == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        } else {
            status = current
        }
        guard status == .authorized || status == .limited else { throw PhotoLibraryError.denied }
    }

    static func saveImage(at url: URL) async throws {
        try checkExists(url)
        try await ensureAddAccess()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: url, options: nil)
        }
    }

    static func saveVideo(at url: URL) async throws {
        try checkExists(url)
        try await ensureAddAccess()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .video, fileURL: url, options: nil)
        }
    }

    /// Saves a still + paired video as one Live Photo.
    static func saveLivePhoto(_ pair: LivePhotoPair) async throws {
        try checkExists(pair.imageURL)
        try checkExists(pair.videoURL)
        try await ensureAddAccess()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            request.addResource(with: .photo, fileURL: pair.imageURL, options: options)
            request.addResource(with: .pairedVideo, fileURL: pair.videoURL, options: options)
        }
    }

    private static func checkExists(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { throw PhotoLibraryError.missingFile }
    }
}
