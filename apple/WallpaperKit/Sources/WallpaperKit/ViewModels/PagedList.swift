import Combine
import Foundation

/// Cursor-based infinite list (`items` + `next_cursor`).
///
/// - `refresh()` reloads from the first page and invalidates in-flight loads.
/// - `loadMoreIfNeeded(currentItem:)` fetches the next page when a cell near
///   the end appears; concurrent and post-end calls are ignored.
/// - Items are de-duplicated by id across pages.
@MainActor
public final class PagedList<Item: Codable & Identifiable & Sendable>: ObservableObject {
    public typealias Fetch = (_ cursor: String?) async throws -> Page<Item>

    @Published public private(set) var items: [Item] = []
    @Published public private(set) var isLoading = false
    @Published public private(set) var isLoadingMore = false
    @Published public private(set) var reachedEnd = false
    @Published public private(set) var hasLoaded = false
    @Published public var errorMessage: String?

    public var prefetchDistance = 4
    public private(set) var nextCursor: String?

    private var fetch: Fetch
    private var generation = 0

    public init(fetch: @escaping Fetch) {
        self.fetch = fetch
    }

    public func setFetch(_ fetch: @escaping Fetch) {
        self.fetch = fetch
    }

    public var isEmpty: Bool { hasLoaded && items.isEmpty }

    public func refresh() async {
        generation += 1
        let token = generation
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        do {
            let page = try await fetch(nil)
            guard token == generation else { return }
            items = Self.unique(page.items)
            nextCursor = page.nextCursor
            reachedEnd = page.nextCursor == nil
            hasLoaded = true
        } catch {
            guard token == generation else { return }
            errorMessage = ErrorText.message(for: error)
            if !ErrorText.isCancellation(error) {
                hasLoaded = true
            }
        }
        if token == generation {
            isLoading = false
        }
    }

    public func loadMore() async {
        guard !isLoading, !isLoadingMore, !reachedEnd, let cursor = nextCursor else { return }
        let token = generation
        isLoadingMore = true
        do {
            let page = try await fetch(cursor)
            guard token == generation else { return }
            var seen = Set(items.map(\.id))
            let fresh = page.items.filter { seen.insert($0.id).inserted }
            items.append(contentsOf: fresh)
            nextCursor = page.nextCursor
            reachedEnd = page.nextCursor == nil
        } catch {
            guard token == generation else { return }
            errorMessage = ErrorText.message(for: error)
        }
        if token == generation {
            isLoadingMore = false
        }
    }

    public func loadMoreIfNeeded(currentItem: Item) async {
        guard let index = items.lastIndex(where: { $0.id == currentItem.id }) else { return }
        if index >= items.count - prefetchDistance {
            await loadMore()
        }
    }

    /// Clears everything and cancels the effect of in-flight requests.
    public func reset() {
        generation += 1
        items = []
        nextCursor = nil
        reachedEnd = false
        hasLoaded = false
        isLoading = false
        isLoadingMore = false
        errorMessage = nil
    }

    public func replace(_ item: Item) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        }
    }

    public func remove(id: Item.ID) {
        items.removeAll { $0.id == id }
    }

    public func prepend(_ item: Item) {
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
    }

    static func unique(_ items: [Item]) -> [Item] {
        var seen = Set<Item.ID>()
        return items.filter { seen.insert($0.id).inserted }
    }
}

/// Forwards `objectWillChange` of child objects so SwiftUI views observing a
/// parent view model also refresh when a nested `PagedList` changes.
@MainActor
final class ChangeForwarder {
    private var cancellables: [AnyCancellable] = []

    func forward<Child: ObservableObject, Parent: ObservableObject>(_ child: Child, to parent: Parent)
    where Child.ObjectWillChangePublisher == ObservableObjectPublisher, Parent.ObjectWillChangePublisher == ObservableObjectPublisher {
        cancellables.append(child.objectWillChange.sink { [weak parent] _ in
            parent?.objectWillChange.send()
        })
    }
}
