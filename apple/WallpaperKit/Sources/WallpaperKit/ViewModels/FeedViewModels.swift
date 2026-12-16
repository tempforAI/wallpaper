import Combine
import Foundation

/// Home feed: tabs 推荐 / 最新 / 热门 / 关注 plus category, tag and kind filters.
@MainActor
public final class FeedViewModel: ObservableObject {
    @Published public var tab: FeedTab
    @Published public var category: WallpaperCategory?
    @Published public var tag: String?
    @Published public var kind: WallpaperKind?
    @Published public private(set) var categories: [WallpaperCategory] = []
    @Published public private(set) var popularTags: [PopularTag] = []

    public let list: PagedList<Wallpaper>
    public let pageSize: Int
    private let service: any WallpaperService
    private let forwarder = ChangeForwarder()
    private var loadedQuery: FeedQuery?

    public init(service: any WallpaperService, tab: FeedTab = .recommended, category: WallpaperCategory? = nil, tag: String? = nil, pageSize: Int = 20) {
        self.service = service
        self.tab = tab
        self.category = category
        self.tag = tag
        self.kind = nil
        self.pageSize = pageSize
        self.list = PagedList(fetch: { _ in Page<Wallpaper>.empty })
        list.setFetch { @MainActor [weak self] cursor in
            guard let self else { throw CancellationError() }
            let query = self.currentQuery
            let limit = self.pageSize
            let service = self.service
            return try await service.feed(query, cursor: cursor, limit: limit)
        }
        forwarder.forward(list, to: self)
    }

    public var currentQuery: FeedQuery {
        FeedQuery(tab: tab, category: category?.slug, tag: tag, kind: kind)
    }

    public var hasActiveFilters: Bool {
        category != nil || tag != nil || kind != nil
    }

    /// Loads the first page unless it is already loaded for the current filters.
    public func loadIfNeeded() async {
        if list.hasLoaded, loadedQuery == currentQuery, list.errorMessage == nil { return }
        await reload()
    }

    public func reload() async {
        let query = currentQuery
        await list.refresh()
        if list.errorMessage == nil, query == currentQuery {
            loadedQuery = query
        }
    }

    public func loadFilters() async {
        if categories.isEmpty, let loaded = try? await service.categories() {
            categories = loaded
        }
        if popularTags.isEmpty, let tags = try? await service.popularTags(limit: 30) {
            popularTags = tags
        }
    }

    public func clearFilters() {
        category = nil
        tag = nil
        kind = nil
    }

    /// Applies an updated wallpaper (e.g. after liking it on the detail screen).
    public func update(_ wallpaper: Wallpaper) {
        list.replace(wallpaper)
    }
}

/// Search wallpapers and creators.
@MainActor
public final class SearchViewModel: ObservableObject {
    @Published public var query = ""
    @Published public var kind: WallpaperKind?
    @Published public private(set) var users: [UserProfile] = []
    @Published public private(set) var searchedText: String?

    public let results: PagedList<Wallpaper>
    private let service: any WallpaperService
    private let forwarder = ChangeForwarder()

    public init(service: any WallpaperService) {
        self.service = service
        self.results = PagedList(fetch: { _ in Page<Wallpaper>.empty })
        forwarder.forward(results, to: self)
    }

    public func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results.reset()
            users = []
            searchedText = nil
            return
        }
        searchedText = text
        let kind = self.kind
        let service = self.service
        results.setFetch { cursor in
            try await service.search(text: text, kind: kind, cursor: cursor, limit: 20)
        }
        await results.refresh()
        if let page = try? await service.searchUsers(text: text, cursor: nil) {
            users = page.items
        } else {
            users = []
        }
    }
}

/// Categories and popular tags for the 分类 tab.
@MainActor
public final class CategoriesViewModel: ObservableObject {
    @Published public private(set) var categories: [WallpaperCategory] = []
    @Published public private(set) var tags: [PopularTag] = []
    @Published public private(set) var isLoading = false
    @Published public var errorMessage: String?

    private let service: any WallpaperService

    public init(service: any WallpaperService) {
        self.service = service
    }

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            categories = try await service.categories()
            tags = try await service.popularTags(limit: 30)
            errorMessage = nil
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }
}

/// Where a generic wallpaper list comes from.
public enum WallpaperListSource: Hashable, Sendable {
    case myUploads(WallpaperStatus?)
    case collection(MyCollection)
    case user(String)
    case related(String)

    public var title: String {
        switch self {
        case .myUploads: return String(localized: "我的作品")
        case let .collection(collection): return collection.title
        case .user: return String(localized: "作品")
        case .related: return String(localized: "相似壁纸")
        }
    }

    public var requiresLogin: Bool {
        switch self {
        case .myUploads, .collection: return true
        case .user, .related: return false
        }
    }
}

@MainActor
public final class WallpaperListViewModel: ObservableObject {
    public let source: WallpaperListSource
    public let list: PagedList<Wallpaper>
    @Published public var errorMessage: String?
    private let service: any WallpaperService
    private let forwarder = ChangeForwarder()

    public init(source: WallpaperListSource, service: any WallpaperService) {
        self.source = source
        self.service = service
        self.list = PagedList { cursor in
            switch source {
            case let .myUploads(status): return try await service.myWallpapers(status: status, cursor: cursor)
            case let .collection(collection): return try await service.myCollection(collection, cursor: cursor)
            case let .user(id): return try await service.userWallpapers(id: id, cursor: cursor)
            case let .related(id): return try await service.related(id: id, cursor: cursor)
            }
        }
        forwarder.forward(list, to: self)
    }

    public func loadIfNeeded() async {
        if !list.hasLoaded { await list.refresh() }
    }

    /// Deletes one of the user's own uploads.
    public func delete(_ wallpaper: Wallpaper) async {
        do {
            try await service.deleteWallpaper(id: wallpaper.id)
            list.remove(id: wallpaper.id)
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }
}
