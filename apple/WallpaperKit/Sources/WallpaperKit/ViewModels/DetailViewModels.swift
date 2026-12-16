import Combine
import Foundation

/// Wallpaper detail: like / favorite / follow / download / report.
/// Like and favorite are optimistic and roll back on failure.
@MainActor
public final class DetailViewModel: ObservableObject {
    @Published public private(set) var wallpaper: Wallpaper
    @Published public private(set) var creator: UserProfile?
    @Published public private(set) var related: [Wallpaper] = []
    @Published public private(set) var isLoading = false
    @Published public private(set) var isDownloading = false
    @Published public var errorMessage: String?
    @Published public var infoMessage: String?

    private let service: any WallpaperService
    private let downloads: DownloadManager
    private var cancellables: Set<AnyCancellable> = []

    public init(wallpaper: Wallpaper, service: any WallpaperService, downloads: DownloadManager) {
        self.wallpaper = wallpaper
        self.service = service
        self.downloads = downloads
        downloads.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    public var downloaded: DownloadedWallpaper? {
        downloads.cached(wallpaper.id)
    }

    public var downloadProgress: Double? {
        downloads.progress[wallpaper.id]
    }

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            wallpaper = try await service.wallpaper(id: wallpaper.id)
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
        let creatorId = wallpaper.creator.id
        if !creatorId.isEmpty, let profile = try? await service.user(id: creatorId) {
            creator = profile
        }
        if let page = try? await service.related(id: wallpaper.id, cursor: nil) {
            related = Array(page.items.prefix(12))
        }
    }

    public func toggleLike() async {
        let target = !wallpaper.viewer.liked
        let previous = wallpaper
        wallpaper.viewer.liked = target
        wallpaper.stats.likes = max(0, wallpaper.stats.likes + (target ? 1 : -1))
        do {
            let response = try await service.setLiked(target, wallpaperId: wallpaper.id)
            wallpaper.viewer.liked = response.liked
            wallpaper.stats.likes = response.likes
        } catch {
            wallpaper = previous
            errorMessage = ErrorText.message(for: error)
        }
    }

    public func toggleFavorite() async {
        let target = !wallpaper.viewer.favorited
        let previous = wallpaper
        wallpaper.viewer.favorited = target
        wallpaper.stats.favorites = max(0, wallpaper.stats.favorites + (target ? 1 : -1))
        do {
            let response = try await service.setFavorited(target, wallpaperId: wallpaper.id)
            wallpaper.viewer.favorited = response.favorited
            wallpaper.stats.favorites = response.favorites
        } catch {
            wallpaper = previous
            errorMessage = ErrorText.message(for: error)
        }
    }

    public func toggleFollow() async {
        guard var profile = creator else { return }
        let target = !profile.viewer.following
        do {
            let response = try await service.setFollowing(target, userId: profile.id)
            profile.viewer.following = response.following
            profile.stats.followers = response.followers
            creator = profile
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }

    /// Downloads (or returns the cached) assets. On `402` the wallpaper is
    /// reloaded so the UI shows the purchase options.
    @discardableResult
    public func download() async -> DownloadedWallpaper? {
        isDownloading = true
        defer { isDownloading = false }
        do {
            return try await downloads.download(wallpaper)
        } catch {
            if let apiError = error as? APIError, apiError.isPaymentRequired {
                await load()
            }
            errorMessage = ErrorText.message(for: error)
            return nil
        }
    }

    public func report(reason: String) async {
        do {
            try await service.report(.wallpaper, id: wallpaper.id, reason: reason)
            infoMessage = String(localized: "已收到你的举报，我们会尽快处理")
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }

    public func applyCommentCount(_ count: Int) {
        wallpaper.stats.comments = count
    }
}

/// Comments sheet (newest first) with posting and deleting.
@MainActor
public final class CommentsViewModel: ObservableObject {
    public let wallpaperId: String
    public let list: PagedList<Comment>
    @Published public var draft = ""
    @Published public private(set) var isPosting = false
    @Published public var errorMessage: String?

    private let service: any WallpaperService
    private let forwarder = ChangeForwarder()

    public init(wallpaperId: String, service: any WallpaperService) {
        self.wallpaperId = wallpaperId
        self.service = service
        self.list = PagedList { cursor in
            try await service.comments(wallpaperId: wallpaperId, cursor: cursor)
        }
        forwarder.forward(list, to: self)
    }

    public var canPost: Bool {
        let count = draft.trimmingCharacters(in: .whitespacesAndNewlines).count
        return count >= 1 && count <= 500 && !isPosting
    }

    @discardableResult
    public func post() async -> Bool {
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        guard body.count <= 500 else {
            errorMessage = String(localized: "评论不能超过 500 字")
            return false
        }
        isPosting = true
        defer { isPosting = false }
        do {
            let comment = try await service.postComment(wallpaperId: wallpaperId, body: body, parentId: nil)
            list.prepend(comment)
            draft = ""
            return true
        } catch {
            errorMessage = ErrorText.message(for: error)
            return false
        }
    }

    public func delete(_ comment: Comment) async {
        do {
            try await service.deleteComment(id: comment.id)
            list.remove(id: comment.id)
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }
}

/// Another user's profile with their approved wallpapers.
@MainActor
public final class UserProfileViewModel: ObservableObject {
    public let userId: String
    public let wallpapers: PagedList<Wallpaper>
    @Published public private(set) var profile: UserProfile?
    @Published public var errorMessage: String?

    private let service: any WallpaperService
    private let forwarder = ChangeForwarder()

    public init(userId: String, service: any WallpaperService) {
        self.userId = userId
        self.service = service
        self.wallpapers = PagedList { cursor in
            try await service.userWallpapers(id: userId, cursor: cursor)
        }
        forwarder.forward(wallpapers, to: self)
    }

    public func load() async {
        do {
            profile = try await service.user(id: userId)
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
        if !wallpapers.hasLoaded {
            await wallpapers.refresh()
        }
    }

    public func toggleFollow() async {
        guard var current = profile else { return }
        do {
            let response = try await service.setFollowing(!current.viewer.following, userId: userId)
            current.viewer.following = response.following
            current.stats.followers = response.followers
            profile = current
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }
}

@MainActor
public final class PurchasesViewModel: ObservableObject {
    public let list: PagedList<Purchase>
    private let forwarder = ChangeForwarder()

    public init(service: any WallpaperService) {
        self.list = PagedList { cursor in
            try await service.myPurchases(cursor: cursor)
        }
        forwarder.forward(list, to: self)
    }
}

/// Creator earnings summary and ledger.
@MainActor
public final class EarningsViewModel: ObservableObject {
    @Published public private(set) var currency = "CNY"
    @Published public private(set) var pendingCents = 0
    @Published public private(set) var paidCents = 0
    public let entries: PagedList<LedgerEntry>
    private let forwarder = ChangeForwarder()

    public init(service: any WallpaperService) {
        self.entries = PagedList(fetch: { _ in Page<LedgerEntry>.empty })
        entries.setFetch { @MainActor [weak self] cursor in
            let earnings = try await service.earnings(cursor: cursor)
            if cursor == nil {
                self?.currency = earnings.currency
                self?.pendingCents = earnings.pendingCents
                self?.paidCents = earnings.paidCents
            }
            return earnings.entries
        }
        forwarder.forward(entries, to: self)
    }
}
