import XCTest
@testable import WallpaperKit

private struct Row: Codable, Identifiable, Sendable, Equatable {
    let id: Int
}

/// Records fetch calls; mutated only on the main actor.
@MainActor
private final class FetchLog {
    var cursors: [String?] = []
}

@MainActor
final class FeedViewModelTests: XCTestCase {
    func testFeedPagesUntilTheEnd() async throws {
        let service = MockWallpaperService(tokenStore: InMemoryTokenStore(), latency: 0)
        let model = FeedViewModel(service: service, tab: .latest, pageSize: 20)

        await model.loadIfNeeded()
        XCTAssertEqual(model.list.items.count, 20)
        XCTAssertFalse(model.list.reachedEnd)
        XCTAssertNotNil(model.list.nextCursor)
        XCTAssertNil(model.list.errorMessage)

        await model.list.loadMore()
        XCTAssertEqual(model.list.items.count, 24)
        XCTAssertTrue(model.list.reachedEnd)
        XCTAssertNil(model.list.nextCursor)

        // Past the end nothing more is fetched.
        await model.list.loadMore()
        XCTAssertEqual(model.list.items.count, 24)
        XCTAssertEqual(Set(model.list.items.map(\.id)).count, 24)
    }

    func testLoadIfNeededSkipsWhenAlreadyLoadedAndReloadsOnFilterChange() async throws {
        let service = MockWallpaperService(tokenStore: InMemoryTokenStore(), latency: 0)
        let model = FeedViewModel(service: service, tab: .latest, pageSize: 20)
        await model.loadIfNeeded()
        await model.list.loadMore()
        XCTAssertEqual(model.list.items.count, 24)

        // Same filters: the loaded pages are kept.
        await model.loadIfNeeded()
        XCTAssertEqual(model.list.items.count, 24)

        let categories = try await service.categories()
        model.category = try XCTUnwrap(categories.first { $0.slug == "nature" })
        XCTAssertTrue(model.hasActiveFilters)
        await model.loadIfNeeded()
        XCTAssertFalse(model.list.items.isEmpty)
        XCTAssertTrue(model.list.items.allSatisfy { $0.category?.slug == "nature" })
        XCTAssertTrue(model.list.reachedEnd)

        model.clearFilters()
        XCTAssertFalse(model.hasActiveFilters)
        await model.loadIfNeeded()
        XCTAssertEqual(model.list.items.count, 20)
    }

    func testFollowingTabShowsLoginError() async {
        let service = MockWallpaperService(tokenStore: InMemoryTokenStore(), latency: 0)
        let model = FeedViewModel(service: service, tab: .following)
        await model.loadIfNeeded()
        XCTAssertTrue(model.list.items.isEmpty)
        XCTAssertNotNil(model.list.errorMessage)
        XCTAssertTrue(model.list.hasLoaded)
    }

    func testPagedListPassesCursorsAndDeduplicates() async {
        let log = FetchLog()
        let list = PagedList<Row> { @MainActor cursor in
            log.cursors.append(cursor)
            switch cursor {
            case nil: return Page(items: [Row(id: 1), Row(id: 2), Row(id: 3)], nextCursor: "a")
            case "a": return Page(items: [Row(id: 3), Row(id: 4)], nextCursor: "b")
            default: return Page(items: [Row(id: 5)], nextCursor: nil)
            }
        }

        await list.refresh()
        await list.loadMore()
        await list.loadMore()
        await list.loadMore()

        XCTAssertEqual(log.cursors, [nil, "a", "b"])
        XCTAssertEqual(list.items.map(\.id), [1, 2, 3, 4, 5])
        XCTAssertTrue(list.reachedEnd)
    }

    func testLoadMoreIfNeededOnlyNearTheEnd() async {
        let log = FetchLog()
        let list = PagedList<Row> { @MainActor cursor in
            log.cursors.append(cursor)
            if cursor == nil {
                return Page(items: (1...10).map { Row(id: $0) }, nextCursor: "next")
            }
            return Page(items: [Row(id: 11)], nextCursor: nil)
        }
        list.prefetchDistance = 3
        await list.refresh()

        await list.loadMoreIfNeeded(currentItem: Row(id: 2))
        XCTAssertEqual(log.cursors.count, 1, "far from the end: no fetch")

        await list.loadMoreIfNeeded(currentItem: Row(id: 8))
        XCTAssertEqual(log.cursors, [nil, "next"])
        XCTAssertEqual(list.items.count, 11)
    }

    func testRefreshDiscardsStaleResponses() async throws {
        let log = FetchLog()
        let list = PagedList<Row> { @MainActor cursor in
            log.cursors.append(cursor)
            if log.cursors.count == 1 {
                // The first (stale) request is slow.
                try await Task.sleep(nanoseconds: 300_000_000)
                return Page(items: [Row(id: 100)], nextCursor: "stale")
            }
            return Page(items: [Row(id: 1)], nextCursor: nil)
        }

        let first = Task { await list.refresh() }
        while log.cursors.isEmpty { await Task.yield() }
        await list.refresh()
        await first.value

        XCTAssertEqual(list.items.map(\.id), [1])
        XCTAssertNil(list.nextCursor)
        XCTAssertFalse(list.isLoading)
    }

    func testErrorThenRetry() async {
        let log = FetchLog()
        let list = PagedList<Row> { @MainActor cursor in
            log.cursors.append(cursor)
            if log.cursors.count == 1 { throw APIError.http(status: 500, code: APIErrorCode.internalError, message: "") }
            return Page(items: [Row(id: 1)], nextCursor: nil)
        }
        await list.refresh()
        XCTAssertNotNil(list.errorMessage)
        XCTAssertTrue(list.items.isEmpty)
        XCTAssertTrue(list.isEmpty)

        await list.refresh()
        XCTAssertNil(list.errorMessage)
        XCTAssertEqual(list.items.map(\.id), [1])
    }

    func testReplaceRemovePrepend() async {
        let list = PagedList<Row> { _ in Page(items: [Row(id: 1), Row(id: 2)], nextCursor: nil) }
        await list.refresh()
        list.prepend(Row(id: 3))
        XCTAssertEqual(list.items.map(\.id), [3, 1, 2])
        list.prepend(Row(id: 2))
        XCTAssertEqual(list.items.map(\.id), [2, 3, 1])
        list.remove(id: 3)
        XCTAssertEqual(list.items.map(\.id), [2, 1])
    }
}
