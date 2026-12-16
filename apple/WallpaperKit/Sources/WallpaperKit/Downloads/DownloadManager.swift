import Combine
import Foundation

/// A wallpaper whose assets are on disk.
public struct DownloadedWallpaper: Codable, Hashable, Sendable {
    public let wallpaperId: String
    public let title: String
    public let kind: WallpaperKind
    /// Asset role (raw value) → file name inside `directory`.
    public let files: [String: String]
    public let downloadedAt: Date
    /// Resolved at load time; not persisted so the container path may change.
    public var directory: URL = URL(fileURLWithPath: NSTemporaryDirectory())

    enum CodingKeys: String, CodingKey {
        case wallpaperId, title, kind, files, downloadedAt
    }

    public init(wallpaperId: String, title: String, kind: WallpaperKind, files: [String: String], downloadedAt: Date = Date(), directory: URL) {
        self.wallpaperId = wallpaperId
        self.title = title
        self.kind = kind
        self.files = files
        self.downloadedAt = downloadedAt
        self.directory = directory
    }

    public func url(for role: AssetRole) -> URL? {
        guard let name = files[role.rawValue] else { return nil }
        return directory.appendingPathComponent(name)
    }

    /// Full-resolution still: original (static / dynamic HEIC) or a fallback.
    public var imageURL: URL? {
        url(for: .original) ?? url(for: .livePhotoImage) ?? url(for: .preview)
    }

    /// Looping video for live wallpapers.
    public var videoURL: URL? {
        url(for: .video) ?? url(for: .livePhotoVideo) ?? url(for: .previewVideo)
    }

    public var livePhotoImageURL: URL? { url(for: .livePhotoImage) }
    public var livePhotoVideoURL: URL? { url(for: .livePhotoVideo) ?? url(for: .video) }

    /// A still frame to use as poster (desktop picture under a video, Live Photo still).
    public var posterURL: URL? {
        url(for: .livePhotoImage) ?? url(for: .preview) ?? url(for: .original) ?? url(for: .thumbnail)
    }

    var allFilesExist: Bool {
        !files.isEmpty && files.values.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }
}

public enum DownloadError: Error, LocalizedError {
    case noAssets

    public var errorDescription: String? {
        switch self {
        case .noAssets: return String(localized: "服务器没有返回可下载的文件")
        }
    }
}

/// Downloads wallpaper assets via `POST /v1/wallpapers/{id}/download` into
/// Application Support and remembers them by wallpaper id.
@MainActor
public final class DownloadManager: ObservableObject {
    /// 0...1 for wallpapers currently downloading.
    @Published public private(set) var progress: [String: Double] = [:]
    @Published public private(set) var downloads: [String: DownloadedWallpaper] = [:]

    public let rootDirectory: URL
    public let platform: DownloadPlatform
    private var service: any WallpaperService
    private var inflight: [String: Task<DownloadedWallpaper, Error>] = [:]
    private static let manifestName = "manifest.json"

    public init(service: any WallpaperService, rootDirectory: URL? = nil, platform: DownloadPlatform = .current) {
        self.service = service
        self.platform = platform
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.rootDirectory = support.appendingPathComponent("Wallpapers", isDirectory: true)
        }
        loadManifests()
    }

    public func attach(service: any WallpaperService) {
        self.service = service
    }

    public func cached(_ wallpaperId: String) -> DownloadedWallpaper? {
        guard let item = downloads[wallpaperId], item.allFilesExist else { return nil }
        return item
    }

    public func isDownloading(_ wallpaperId: String) -> Bool {
        progress[wallpaperId] != nil
    }

    /// Returns the cached download or fetches the assets.
    @discardableResult
    public func download(_ wallpaper: Wallpaper) async throws -> DownloadedWallpaper {
        if let existing = cached(wallpaper.id) {
            return existing
        }
        if let task = inflight[wallpaper.id] {
            return try await task.value
        }
        let id = wallpaper.id
        let task = Task { () async throws -> DownloadedWallpaper in
            try await self.performDownload(wallpaper)
        }
        inflight[id] = task
        defer {
            inflight[id] = nil
            progress[id] = nil
        }
        return try await task.value
    }

    public func remove(_ wallpaperId: String) {
        try? FileManager.default.removeItem(at: directory(for: wallpaperId))
        downloads[wallpaperId] = nil
    }

    public func clearAll() {
        try? FileManager.default.removeItem(at: rootDirectory)
        downloads = [:]
    }

    public func diskUsage() -> Int64 {
        DiskUsage.size(of: rootDirectory)
    }

    // MARK: - Private

    private func directory(for wallpaperId: String) -> URL {
        let safe = wallpaperId.replacingOccurrences(of: "/", with: "_")
        return rootDirectory.appendingPathComponent(safe, isDirectory: true)
    }

    private func performDownload(_ wallpaper: Wallpaper) async throws -> DownloadedWallpaper {
        let id = wallpaper.id
        progress[id] = 0
        let response = try await service.download(id: id, platform: platform)
        let assets = Self.selectAssets(response.assets, kind: wallpaper.kind)
        guard !assets.isEmpty else { throw DownloadError.noAssets }

        let folder = directory(for: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [String: String] = [:]
        let total = Double(assets.count)
        for (index, asset) in assets.enumerated() {
            let name = asset.role.rawValue + "." + Self.fileExtension(for: asset)
            let destination = folder.appendingPathComponent(name)
            let base = Double(index)
            try await AssetFetcher.fetch(asset.url, to: destination) { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.progress[id] != nil else { return }
                    self.progress[id] = min(1, (base + fraction) / total)
                }
            }
            files[asset.role.rawValue] = name
        }

        let item = DownloadedWallpaper(wallpaperId: id, title: wallpaper.title, kind: wallpaper.kind, files: files, downloadedAt: Date(), directory: folder)
        let data = try JSONCoding.makeEncoder().encode(item)
        try data.write(to: folder.appendingPathComponent(Self.manifestName), options: .atomic)
        downloads[id] = item
        return item
    }

    private func loadManifests() {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil) else { return }
        let decoder = JSONCoding.makeDecoder()
        var loaded: [String: DownloadedWallpaper] = [:]
        for entry in entries {
            let manifest = entry.appendingPathComponent(Self.manifestName)
            guard let data = try? Data(contentsOf: manifest),
                  var item = try? decoder.decode(DownloadedWallpaper.self, from: data)
            else { continue }
            item.directory = entry
            if item.allFilesExist {
                loaded[item.wallpaperId] = item
            }
        }
        downloads = loaded
    }

    /// Chooses which of the returned assets to keep on this device.
    nonisolated static func selectAssets(_ assets: [Asset], kind: WallpaperKind) -> [Asset] {
        let wanted: [AssetRole]
        switch kind {
        case .live:
            wanted = [.video, .livePhotoImage, .livePhotoVideo, .preview]
        case .still, .dynamicHEIC:
            wanted = [.original]
        }
        var selected = assets.filter { wanted.contains($0.role) }
        let hasMain = selected.contains { $0.role == .original || $0.role == .video || $0.role == .livePhotoVideo }
        if !hasMain {
            // Fall back to previews so the user still gets something usable.
            let fallbackRole: AssetRole = kind == .live ? .previewVideo : .preview
            if let fallback = assets.first(where: { $0.role == fallbackRole }) {
                selected.append(fallback)
            }
        }
        // One asset per role.
        var seen = Set<AssetRole>()
        return selected.filter { seen.insert($0.role).inserted }
    }

    nonisolated static func fileExtension(for asset: Asset) -> String {
        switch asset.contentType.lowercased() {
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/png": return "png"
        case "image/heic", "image/heif": return "heic"
        case "image/webp": return "webp"
        case "video/mp4": return "mp4"
        case "video/quicktime": return "mov"
        default:
            let ext = URL(string: asset.url)?.pathExtension ?? ""
            return ext.isEmpty ? "bin" : ext.lowercased()
        }
    }
}

/// Fetches one asset URL (http(s), file or mock) to a local file.
enum AssetFetcher {
    static func fetch(_ urlString: String, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let url = URL(string: urlString) else { throw APIError.invalidURL }
        if MockMedia.isMock(url) {
            progress(0.2)
            try await MockMedia.materialize(url, to: destination)
            progress(1)
        } else if url.isFileURL {
            let fileManager = FileManager.default
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: url, to: destination)
            progress(1)
        } else {
            try await FileTransfer.download(from: url, to: destination, progress: progress)
        }
    }
}
