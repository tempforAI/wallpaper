import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picked file ready to upload, with its metadata and a generated thumbnail.
public struct PreparedMedia: Sendable, Hashable {
    public var fileURL: URL
    public var contentType: String
    public var isVideo: Bool
    public var width: Int
    public var height: Int
    public var durationMs: Int?
    public var sizeBytes: Int64
    public var thumbnailURL: URL
    public var thumbnailWidth: Int
    public var thumbnailHeight: Int
    public var thumbnailSizeBytes: Int64

    /// HEIC stills may be macOS dynamic (time-of-day) wallpapers.
    public var isHEIC: Bool { contentType == "image/heic" }

    public var suggestedKind: WallpaperKind { isVideo ? .live : .still }
}

public enum MediaError: Error, LocalizedError {
    case unreadable
    case unsupportedType
    case noVideoTrack
    case tooLarge(isVideo: Bool)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .unreadable: return String(localized: "无法读取所选文件")
        case .unsupportedType: return String(localized: "不支持的文件格式，请选择 JPEG、PNG、HEIC、WebP 图片或 MP4、MOV 视频")
        case .noVideoTrack: return String(localized: "视频中没有画面轨道")
        case let .tooLarge(isVideo): return isVideo ? String(localized: "视频不能超过 300 MB") : String(localized: "图片不能超过 50 MB")
        case .encodingFailed: return String(localized: "生成缩略图失败")
        }
    }
}

/// Validates picked media, reads dimensions and builds thumbnails with
/// ImageIO (stills) or AVAssetImageGenerator (video poster frames).
public enum MediaProcessor {
    public static let allowedImageTypes: Set<String> = ["image/jpeg", "image/png", "image/heic", "image/webp"]
    public static let maxImageBytes: Int64 = 50 * 1024 * 1024
    public static let maxVideoBytes: Int64 = 300 * 1024 * 1024
    public static let thumbnailMaxPixel = 960

    public static func prepare(fileAt url: URL, workDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("Upload", isDirectory: true)) async throws -> PreparedMedia {
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let ext = url.pathExtension.lowercased()
        if let type = UTType(filenameExtension: ext), type.conforms(to: .movie) {
            return try await prepareVideo(at: url, workDirectory: workDirectory)
        }
        return try prepareImage(at: url, workDirectory: workDirectory)
    }

    // MARK: - Images

    static func prepareImage(at url: URL, workDirectory: URL) throws -> PreparedMedia {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw MediaError.unreadable
        }
        let typeIdentifier = CGImageSourceGetType(source).map { $0 as String }
        var mime = typeIdentifier.flatMap { UTType($0)?.preferredMIMEType } ?? ""
        if mime == "image/heif" { mime = "image/heic" }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        var width = properties[kCGImagePropertyPixelWidth as String] as? Int ?? 0
        var height = properties[kCGImagePropertyPixelHeight as String] as? Int ?? 0
        let orientation = properties[kCGImagePropertyOrientation as String] as? Int ?? 1
        if (5...8).contains(orientation) {
            swap(&width, &height)
        }

        var fileURL = url
        if !allowedImageTypes.contains(mime) {
            // GIF, TIFF, BMP...: re-encode as JPEG at full size with orientation applied.
            guard let image = ImageLoader.downsample(source: source, maxPixelSize: max(width, height)) else {
                throw MediaError.unsupportedType
            }
            fileURL = workDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
            try writeJPEG(image, to: fileURL, quality: 0.92)
            mime = "image/jpeg"
            width = image.width
            height = image.height
        }

        let size = fileSize(fileURL)
        guard size <= maxImageBytes else { throw MediaError.tooLarge(isVideo: false) }

        guard let thumbnail = ImageLoader.downsample(source: source, maxPixelSize: thumbnailMaxPixel) else {
            throw MediaError.encodingFailed
        }
        if width == 0 || height == 0 {
            width = thumbnail.width
            height = thumbnail.height
        }
        let thumbnailURL = workDirectory.appendingPathComponent(UUID().uuidString + "-thumb.jpg")
        try writeJPEG(thumbnail, to: thumbnailURL, quality: 0.85)

        return PreparedMedia(
            fileURL: fileURL,
            contentType: mime,
            isVideo: false,
            width: width,
            height: height,
            durationMs: nil,
            sizeBytes: size,
            thumbnailURL: thumbnailURL,
            thumbnailWidth: thumbnail.width,
            thumbnailHeight: thumbnail.height,
            thumbnailSizeBytes: fileSize(thumbnailURL)
        )
    }

    // MARK: - Video

    static func prepareVideo(at url: URL, workDirectory: URL) async throws -> PreparedMedia {
        let mime: String
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v": mime = "video/mp4"
        case "mov", "qt": mime = "video/quicktime"
        default: throw MediaError.unsupportedType
        }
        let size = fileSize(url)
        guard size <= maxVideoBytes else { throw MediaError.tooLarge(isVideo: true) }

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw MediaError.noVideoTrack }
        let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
        let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let width = Int(abs(rect.width).rounded())
        let height = Int(abs(rect.height).rounded())
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        let durationMs: Int? = seconds.isFinite && seconds > 0 ? Int((seconds * 1000).rounded()) : nil

        let poster = try await posterFrame(for: asset, seconds: seconds)
        let thumbnailURL = workDirectory.appendingPathComponent(UUID().uuidString + "-poster.jpg")
        try writeJPEG(poster, to: thumbnailURL, quality: 0.85)

        return PreparedMedia(
            fileURL: url,
            contentType: mime,
            isVideo: true,
            width: width,
            height: height,
            durationMs: durationMs,
            sizeBytes: size,
            thumbnailURL: thumbnailURL,
            thumbnailWidth: poster.width,
            thumbnailHeight: poster.height,
            thumbnailSizeBytes: fileSize(thumbnailURL)
        )
    }

    public static func posterFrame(for asset: AVAsset, seconds: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: thumbnailMaxPixel, height: thumbnailMaxPixel)
        let target = seconds.isFinite && seconds > 0 ? min(1.0, seconds / 2) : 0
        let (image, _) = try await generator.image(at: CMTime(seconds: target, preferredTimescale: 600))
        return image
    }

    // MARK: - Helpers

    public static func writeJPEG(_ image: CGImage, to url: URL, quality: Double) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw MediaError.encodingFailed
        }
        let options: [String: Any] = [kCGImageDestinationLossyCompressionQuality as String: quality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw MediaError.encodingFailed }
    }

    public static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    /// Copies a security-scoped or picker-provided file into a private temporary location.
    public static func importCopy(of url: URL, workDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("Upload", isDirectory: true)) throws -> URL {
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let ext = url.pathExtension.isEmpty ? "bin" : url.pathExtension
        let destination = workDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
        try FileManager.default.copyItem(at: url, to: destination)
        return destination
    }
}
