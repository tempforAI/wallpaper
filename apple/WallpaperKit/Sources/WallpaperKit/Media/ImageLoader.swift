import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

#if os(macOS)
import AppKit
public typealias PlatformImage = NSImage

extension NSImage {
    public convenience init(cgImageValue: CGImage) {
        self.init(cgImage: cgImageValue, size: NSSize(width: cgImageValue.width, height: cgImageValue.height))
    }
}
#else
import UIKit
public typealias PlatformImage = UIImage

extension UIImage {
    public convenience init(cgImageValue: CGImage) {
        self.init(cgImage: cgImageValue)
    }
}
#endif

public enum ImageLoaderError: Error, LocalizedError {
    case invalidURL
    case badStatus(Int)
    case decodingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return String(localized: "图片地址无效")
        case .badStatus: return String(localized: "图片加载失败")
        case .decodingFailed: return String(localized: "图片解码失败")
        }
    }
}

private final class ImageBox {
    let image: CGImage

    init(_ image: CGImage) {
        self.image = image
    }
}

/// Loads, downsamples and caches images (memory + disk).
/// Supports `http(s)://`, `file://` and the offline `mock://` scheme.
public actor ImageLoader {
    public static let shared = ImageLoader()

    private let memory: NSCache<NSString, ImageBox>
    private var inflight: [String: Task<CGImage, Error>] = [:]
    private let session: URLSession
    private let directory: URL

    public init(session: URLSession = .shared, directory: URL? = nil) {
        let cache = NSCache<NSString, ImageBox>()
        cache.totalCostLimit = 160 * 1024 * 1024
        self.memory = cache
        self.session = session
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.directory = directory ?? caches.appendingPathComponent("ImageCache", isDirectory: true)
    }

    /// Returns an image whose longer side is at most `maxPixelSize` pixels.
    public func image(for urlString: String, maxPixelSize: Int) async throws -> CGImage {
        let key = "\(urlString)#\(maxPixelSize)"
        if let box = memory.object(forKey: key as NSString) {
            return box.image
        }
        if let task = inflight[key] {
            return try await task.value
        }
        let session = self.session
        let directory = self.directory
        let task = Task.detached(priority: .userInitiated) { () throws -> CGImage in
            try await ImageLoader.load(urlString: urlString, maxPixelSize: maxPixelSize, session: session, directory: directory)
        }
        inflight[key] = task
        do {
            let image = try await task.value
            inflight[key] = nil
            memory.setObject(ImageBox(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
            return image
        } catch {
            inflight[key] = nil
            throw error
        }
    }

    public func clearCache() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
    }

    public func diskUsage() -> Int64 {
        DiskUsage.size(of: directory)
    }

    // MARK: - Loading

    static func load(urlString: String, maxPixelSize: Int, session: URLSession, directory: URL) async throws -> CGImage {
        guard let url = URL(string: urlString) else { throw ImageLoaderError.invalidURL }
        if MockMedia.isMock(url) {
            guard let image = MockMedia.renderImage(for: url, maxPixelSize: maxPixelSize) else {
                throw ImageLoaderError.decodingFailed
            }
            return image
        }

        let data: Data
        if url.isFileURL {
            data = try Data(contentsOf: url)
        } else {
            let file = directory.appendingPathComponent(cacheFileName(for: urlString))
            if let cached = try? Data(contentsOf: file) {
                data = cached
            } else {
                let (downloaded, response) = try await session.data(from: url)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw ImageLoaderError.badStatus(http.statusCode)
                }
                data = downloaded
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? downloaded.write(to: file, options: .atomic)
            }
        }
        guard let image = downsample(data: data, maxPixelSize: maxPixelSize) else {
            throw ImageLoaderError.decodingFailed
        }
        return image
    }

    /// Decodes with ImageIO, applying EXIF orientation and downsampling.
    public static func downsample(data: Data, maxPixelSize: Int) -> CGImage? {
        let sourceOptions: [String: Any] = [kCGImageSourceShouldCache as String: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else { return nil }
        return downsample(source: source, maxPixelSize: maxPixelSize)
    }

    public static func downsample(source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        var limit = maxPixelSize
        if limit <= 0 {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
            let width = properties?[kCGImagePropertyPixelWidth as String] as? Int ?? 4096
            let height = properties?[kCGImagePropertyPixelHeight as String] as? Int ?? 4096
            limit = max(width, height)
        }
        let options: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceShouldCacheImmediately as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: limit,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func cacheFileName(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public enum DiskUsage {
    public static func size(of directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: [],
            errorHandler: nil
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }

    public static func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
