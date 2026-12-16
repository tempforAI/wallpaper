import Combine
import CoreGraphics
import Foundation
import ImageIO

/// Publish flow: pick media → fill in details → presigned uploads with
/// progress → `POST /v1/wallpapers` (lands as `pending` until reviewed).
@MainActor
public final class UploadViewModel: ObservableObject {
    @Published public var title = ""
    @Published public var details = ""
    @Published public var tagsText = ""
    @Published public var kind: WallpaperKind = .still
    @Published public var access: AccessLevel = .free
    @Published public var priceTier: String?
    @Published public var categoryId: String?

    @Published public private(set) var media: PreparedMedia?
    @Published public private(set) var thumbnail: CGImage?
    @Published public private(set) var categories: [WallpaperCategory] = []
    @Published public private(set) var tiers: [TierProduct] = []
    @Published public private(set) var isPreparing = false
    @Published public private(set) var isPublishing = false
    @Published public private(set) var progress: Double = 0
    @Published public private(set) var stage: String?
    @Published public private(set) var published: Wallpaper?
    @Published public var errorMessage: String?

    private let service: any WallpaperService

    public init(service: any WallpaperService) {
        self.service = service
    }

    public var tags: [String] {
        let separators = CharacterSet(charactersIn: ",，#、 \n")
        var seen = Set<String>()
        return tagsText.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.count <= 20 && seen.insert($0.lowercased()).inserted }
            .prefix(10)
            .map { $0 }
    }

    /// Kinds that make sense for the picked file.
    public var availableKinds: [WallpaperKind] {
        guard let media else { return [.still] }
        if media.isVideo { return [.live] }
        return media.isHEIC ? [.still, .dynamicHEIC] : [.still]
    }

    public var canPublish: Bool {
        guard media != nil, !isPublishing, !isPreparing else { return false }
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if access == .paid && priceTier == nil { return false }
        return true
    }

    public func loadOptions() async {
        if categories.isEmpty, let loaded = try? await service.categories() {
            categories = loaded
        }
        if tiers.isEmpty, let products = try? await service.storeProducts() {
            tiers = products.tiers
            if priceTier == nil { priceTier = products.tiers.first?.id }
        }
    }

    /// Validates the file and generates its thumbnail.
    public func prepare(fileAt url: URL) async {
        isPreparing = true
        defer { isPreparing = false }
        published = nil
        do {
            let prepared = try await MediaProcessor.prepare(fileAt: url)
            media = prepared
            kind = prepared.suggestedKind
            if let source = CGImageSourceCreateWithURL(prepared.thumbnailURL as CFURL, nil) {
                thumbnail = CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
            if title.isEmpty {
                title = url.deletingPathExtension().lastPathComponent
                    .replacingOccurrences(of: "_", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                if title.count > 40 || UUID(uuidString: title) != nil { title = "" }
            }
        } catch {
            media = nil
            thumbnail = nil
            errorMessage = ErrorText.message(for: error)
        }
    }

    public func clearMedia() {
        media = nil
        thumbnail = nil
        kind = .still
    }

    @discardableResult
    public func publish() async -> Wallpaper? {
        guard let media else {
            errorMessage = String(localized: "请先选择图片或视频")
            return nil
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            errorMessage = String(localized: "请填写标题")
            return nil
        }
        if access == .paid && priceTier == nil {
            errorMessage = String(localized: "请选择价格档位")
            return nil
        }
        let effectiveKind = availableKinds.contains(kind) ? kind : media.suggestedKind

        isPublishing = true
        progress = 0
        defer {
            isPublishing = false
            stage = nil
        }

        let mainRole: AssetRole = media.isVideo ? .video : .original
        let mainExt = media.fileURL.pathExtension.isEmpty ? (media.isVideo ? "mp4" : "jpg") : media.fileURL.pathExtension
        // Progress: main file 85 %, thumbnail 10 %, create 5 %.
        do {
            stage = String(localized: "正在上传文件…")
            let mainKey = try await uploadFile(
                media.fileURL,
                filename: "original." + mainExt.lowercased(),
                contentType: media.contentType,
                size: media.sizeBytes,
                role: mainRole,
                progressRange: 0...0.85
            )
            stage = String(localized: "正在上传缩略图…")
            let thumbKey = try await uploadFile(
                media.thumbnailURL,
                filename: "thumbnail.jpg",
                contentType: "image/jpeg",
                size: media.thumbnailSizeBytes,
                role: .thumbnail,
                progressRange: 0.85...0.95
            )
            stage = String(localized: "正在提交审核…")
            let request = CreateWallpaperRequest(
                title: cleanTitle,
                description: details.trimmingCharacters(in: .whitespacesAndNewlines),
                kind: effectiveKind,
                categoryId: categoryId,
                tags: tags,
                access: access,
                priceTier: access == .paid ? priceTier : nil,
                assets: [
                    AssetInput(role: mainRole, key: mainKey, contentType: media.contentType, width: media.width, height: media.height, sizeBytes: media.sizeBytes, durationMs: media.durationMs),
                    AssetInput(role: .thumbnail, key: thumbKey, contentType: "image/jpeg", width: media.thumbnailWidth, height: media.thumbnailHeight, sizeBytes: media.thumbnailSizeBytes),
                ]
            )
            let wallpaper = try await service.createWallpaper(request)
            progress = 1
            published = wallpaper
            resetForm()
            return wallpaper
        } catch {
            errorMessage = ErrorText.message(for: error)
            return nil
        }
    }

    /// Clears the "submitted for review" state after the user has seen it.
    public func acknowledgePublished() {
        published = nil
        progress = 0
    }

    public func resetForm() {
        title = ""
        details = ""
        tagsText = ""
        access = .free
        categoryId = nil
        media = nil
        thumbnail = nil
        kind = .still
    }

    private func uploadFile(_ url: URL, filename: String, contentType: String, size: Int64, role: AssetRole, progressRange: ClosedRange<Double>) async throws -> String {
        let ticket = try await service.createUpload(UploadRequest(filename: filename, contentType: contentType, sizeBytes: size, role: role))
        let lower = progressRange.lowerBound
        let span = progressRange.upperBound - progressRange.lowerBound
        try await service.upload(fileAt: url, using: ticket) { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, self.isPublishing else { return }
                self.progress = max(self.progress, lower + span * fraction)
            }
        }
        progress = progressRange.upperBound
        return ticket.key
    }
}
