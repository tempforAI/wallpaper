import XCTest
@testable import WallpaperKit

final class MockServiceTests: XCTestCase {
    private func makeService() -> MockWallpaperService {
        MockWallpaperService(tokenStore: InMemoryTokenStore(), latency: 0)
    }

    private func signIn(_ service: MockWallpaperService) async throws {
        _ = try await service.verifyPhone(phone: "+8613800000000", code: MockWallpaperService.phoneCode)
    }

    private func assertAPIError(_ status: Int, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected HTTP \(status)", file: file, line: line)
        } catch let error as APIError {
            XCTAssertEqual(error.status, status, file: file, line: line)
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }

    func testFeedPagesThroughAllTwentyFourWallpapers() async throws {
        let service = makeService()
        var cursor: String?
        var ids: [String] = []
        var pageSizes: [Int] = []
        repeat {
            let page = try await service.feed(FeedQuery(tab: .latest), cursor: cursor, limit: 10)
            pageSizes.append(page.items.count)
            ids.append(contentsOf: page.items.map(\.id))
            cursor = page.nextCursor
        } while cursor != nil

        XCTAssertEqual(pageSizes, [10, 10, 4])
        XCTAssertEqual(ids.count, 24)
        XCTAssertEqual(Set(ids).count, 24, "no duplicates across pages")
    }

    func testLatestIsSortedNewestFirst() async throws {
        let service = makeService()
        let page = try await service.feed(FeedQuery(tab: .latest), cursor: nil, limit: 24)
        let dates = page.items.map(\.createdAt)
        XCTAssertEqual(dates, dates.sorted(by: >))
    }

    func testCategoriesAndFilters() async throws {
        let service = makeService()
        let categories = try await service.categories()
        XCTAssertEqual(categories.map(\.name), ["自然", "城市", "动漫", "抽象", "极简", "太空", "动物", "游戏"])

        let nature = try await service.feed(FeedQuery(tab: .latest, category: "nature"), cursor: nil, limit: 50)
        XCTAssertFalse(nature.items.isEmpty)
        XCTAssertTrue(nature.items.allSatisfy { $0.category?.slug == "nature" })

        let live = try await service.feed(FeedQuery(tab: .latest, kind: .live), cursor: nil, limit: 50)
        XCTAssertFalse(live.items.isEmpty)
        XCTAssertTrue(live.items.allSatisfy { $0.kind == .live })
        XCTAssertTrue(live.items.allSatisfy { $0.previewVideoUrl != nil }, "live wallpapers carry a preview video")
    }

    func testMockMediaURLsUseMockScheme() async throws {
        let service = makeService()
        let page = try await service.feed(FeedQuery(), cursor: nil, limit: 24)
        for wallpaper in page.items {
            XCTAssertTrue(wallpaper.thumbnailUrl.hasPrefix("mock://"), wallpaper.thumbnailUrl)
        }
    }

    func testFollowingTabRequiresLogin() async throws {
        let service = makeService()
        await assertAPIError(401) {
            _ = try await service.feed(FeedQuery(tab: .following), cursor: nil, limit: 20)
        }
        try await signIn(service)
        let page = try await service.feed(FeedQuery(tab: .following), cursor: nil, limit: 20)
        XCTAssertFalse(page.items.isEmpty)
    }

    func testLikeRequiresLoginAndToggles() async throws {
        let service = makeService()
        let target = try await service.feed(FeedQuery(tab: .latest), cursor: nil, limit: 1).items[0]

        await assertAPIError(401) {
            _ = try await service.setLiked(true, wallpaperId: target.id)
        }

        try await signIn(service)
        let liked = try await service.setLiked(true, wallpaperId: target.id)
        XCTAssertTrue(liked.liked)
        XCTAssertEqual(liked.likes, target.stats.likes + 1)

        let detail = try await service.wallpaper(id: target.id)
        XCTAssertTrue(detail.viewer.liked)
        let likes = try await service.myCollection(.likes, cursor: nil)
        XCTAssertEqual(likes.items.map(\.id), [target.id])

        // Liking twice is idempotent.
        let again = try await service.setLiked(true, wallpaperId: target.id)
        XCTAssertEqual(again.likes, target.stats.likes + 1)

        let unliked = try await service.setLiked(false, wallpaperId: target.id)
        XCTAssertFalse(unliked.liked)
        XCTAssertEqual(unliked.likes, target.stats.likes)
        let afterUnlike = try await service.myCollection(.likes, cursor: nil)
        XCTAssertTrue(afterUnlike.items.isEmpty)
    }

    func testWrongPhoneCodeIsRejected() async throws {
        let service = makeService()
        await assertAPIError(400) {
            _ = try await service.verifyPhone(phone: "+8613800000000", code: "000000")
        }
        XCTAssertFalse(service.isAuthenticated)
        try await signIn(service)
        XCTAssertTrue(service.isAuthenticated)
        await service.logout()
        XCTAssertFalse(service.isAuthenticated)
    }

    func testFreeDownloadWorksAnonymously() async throws {
        let service = makeService()
        let page = try await service.feed(FeedQuery(tab: .latest, access: .free), cursor: nil, limit: 50)
        let free = try XCTUnwrap(page.items.first)
        XCTAssertTrue(free.viewer.entitled)
        let response = try await service.download(id: free.id, platform: .macos)
        XCTAssertFalse(response.assets.isEmpty)
    }

    func testMembershipWallpaperNeedsMembership() async throws {
        let service = makeService()
        let page = try await service.feed(FeedQuery(tab: .latest, access: .membership), cursor: nil, limit: 50)
        let locked = try XCTUnwrap(page.items.first)

        await assertAPIError(401) {
            _ = try await service.download(id: locked.id, platform: .ios)
        }
        try await signIn(service)
        await assertAPIError(402) {
            _ = try await service.download(id: locked.id, platform: .ios)
        }

        let monthly = try XCTUnwrap(MockData.membershipProducts.first)
        let result = try await service.submitMockPurchase(productId: monthly.appleProductId, wallpaperId: nil)
        XCTAssertTrue(result.me.isMember)
        XCTAssertEqual(result.purchase.kind, .membership)

        let unlocked = try await service.wallpaper(id: locked.id)
        XCTAssertTrue(unlocked.viewer.entitled)
        let response = try await service.download(id: locked.id, platform: .ios)
        XCTAssertFalse(response.assets.isEmpty)
    }

    func testTierPurchaseUnlocksOneWallpaper() async throws {
        let service = makeService()
        try await signIn(service)
        let page = try await service.feed(FeedQuery(tab: .latest, access: .paid), cursor: nil, limit: 50)
        let locked = try XCTUnwrap(page.items.first { !$0.viewer.owned })
        let price = try XCTUnwrap(locked.price)
        let product = try XCTUnwrap(MockData.tierProducts.first { $0.id == price.tier || $0.appleProductId == price.appleProductId })

        await assertAPIError(402) {
            _ = try await service.download(id: locked.id, platform: .macos)
        }
        let result = try await service.submitMockPurchase(productId: product.appleProductId, wallpaperId: locked.id)
        XCTAssertEqual(result.purchase.wallpaperId, locked.id)

        let owned = try await service.wallpaper(id: locked.id)
        XCTAssertTrue(owned.viewer.owned)
        XCTAssertTrue(owned.viewer.entitled)
        _ = try await service.download(id: locked.id, platform: .macos)

        let purchases = try await service.myPurchases(cursor: nil)
        XCTAssertTrue(purchases.items.contains { $0.wallpaperId == locked.id })
    }

    func testCommentsPostAndDelete() async throws {
        let service = makeService()
        let target = try await service.feed(FeedQuery(tab: .latest), cursor: nil, limit: 1).items[0]
        try await signIn(service)
        let before = try await service.comments(wallpaperId: target.id, cursor: nil)
        let comment = try await service.postComment(wallpaperId: target.id, body: "好看", parentId: nil)
        XCTAssertEqual(comment.body, "好看")
        let after = try await service.comments(wallpaperId: target.id, cursor: nil)
        XCTAssertTrue(after.items.contains { $0.id == comment.id })
        let detail = try await service.wallpaper(id: target.id)
        XCTAssertEqual(detail.stats.comments, target.stats.comments + 1)
        try await service.deleteComment(id: comment.id)
        let remaining = try await service.comments(wallpaperId: target.id, cursor: nil)
        XCTAssertFalse(remaining.items.contains { $0.id == comment.id })
        XCTAssertEqual(remaining.items.map(\.id), before.items.map(\.id))
    }

    func testPaginateHandlesBadCursors() {
        let items = Array(0..<5).map { String($0) }
        XCTAssertEqual(MockWallpaperService.paginate(items, cursor: "99", limit: 2).items, [])
        XCTAssertEqual(MockWallpaperService.paginate(items, cursor: "-3", limit: 2).items, ["0", "1"])
        XCTAssertEqual(MockWallpaperService.paginate(items, cursor: "junk", limit: 2).items, ["0", "1"])
        XCTAssertNil(MockWallpaperService.paginate(items, cursor: "3", limit: 2).nextCursor)
        XCTAssertEqual(MockWallpaperService.paginate(items, cursor: nil, limit: 2).nextCursor, "2")
    }
}
