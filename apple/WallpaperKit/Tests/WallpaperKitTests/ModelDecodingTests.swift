import XCTest
@testable import WallpaperKit

final class ModelDecodingTests: XCTestCase {
    private let decoder = JSONCoding.makeDecoder()

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try decoder.decode(type, from: Data(json.utf8))
    }

    func testDecodesWallpaperFromContract() throws {
        let wallpaper = try decode(Wallpaper.self, Fixtures.wallpaperJSON)
        XCTAssertEqual(wallpaper.id, "22222222-2222-4222-8222-222222222222")
        XCTAssertEqual(wallpaper.kind, .live)
        XCTAssertEqual(wallpaper.access, .paid)
        XCTAssertEqual(wallpaper.price?.amountCents, 600)
        XCTAssertEqual(wallpaper.price?.appleProductId, "com.tempforai.wallpaper.tier1")
        XCTAssertEqual(wallpaper.durationMs, 5000)
        XCTAssertEqual(wallpaper.previewVideoUrl, "https://cdn.example.com/p.mp4")
        XCTAssertEqual(wallpaper.category?.name, "自然")
        XCTAssertEqual(wallpaper.tags, ["ocean", "4k"])
        XCTAssertEqual(wallpaper.creator.displayName, "Alice")
        XCTAssertEqual(wallpaper.stats.downloads, 4)
        XCTAssertTrue(wallpaper.viewer.favorited)
        XCTAssertFalse(wallpaper.viewer.entitled)
        XCTAssertTrue(wallpaper.requiresPurchase)
        // Nanosecond precision is accepted and truncated to milliseconds.
        let expected = try XCTUnwrap(RFC3339.parse("2026-12-16T08:30:15.123Z"))
        XCTAssertEqual(wallpaper.createdAt.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001)
    }

    func testStaticKindAndUnknownValuesAreLenient() throws {
        let json = """
        {"id": "x", "title": "T", "kind": "static", "status": "brand_new_status", "access": "free",
         "price": null, "width": 100, "height": 200, "thumbnail_url": "t", "preview_url": "p",
         "creator": {"id": "u", "display_name": "U"}, "created_at": "2026-12-16T00:00:00Z"}
        """
        let wallpaper = try decode(Wallpaper.self, json)
        XCTAssertEqual(wallpaper.kind, .still)
        XCTAssertEqual(wallpaper.status, .pending)
        XCTAssertNil(wallpaper.price)
        XCTAssertEqual(wallpaper.tags, [])
        XCTAssertEqual(wallpaper.stats, WallpaperStats())
        XCTAssertEqual(wallpaper.viewer, WallpaperViewer())
        XCTAssertNil(wallpaper.category)

        let dynamic = try decode(WallpaperKind.self, "\"dynamic\"")
        XCTAssertEqual(dynamic, .dynamicHEIC)
        let unknownRole = try decode(AssetRole.self, "\"hologram\"")
        XCTAssertEqual(unknownRole, .other)
    }

    func testDecodesMeAndAuthResponse() throws {
        let auth = try decode(AuthResponse.self, Fixtures.authJSON(access: "a1", refresh: "r1"))
        XCTAssertEqual(auth.accessToken, "a1")
        XCTAssertEqual(auth.refreshToken, "r1")
        XCTAssertEqual(auth.expiresIn, 3600)
        XCTAssertEqual(auth.user.displayName, "Alice")
        XCTAssertEqual(auth.user.email, "a@example.com")
        XCTAssertNil(auth.user.phone)
        XCTAssertEqual(auth.user.role, .user)
        XCTAssertTrue(auth.user.membership.active)
        XCTAssertEqual(auth.user.membership.productId, "member_monthly")
        XCTAssertNotNil(auth.user.membership.expiresAt)
    }

    func testDecodesPageWithNullCursor() throws {
        let page = try decode(Page<Wallpaper>.self, Fixtures.pageJSON(items: [Fixtures.wallpaperJSON], next: nil))
        XCTAssertEqual(page.items.count, 1)
        XCTAssertNil(page.nextCursor)

        let next = try decode(Page<Wallpaper>.self, Fixtures.pageJSON(items: [], next: "abc"))
        XCTAssertEqual(next.nextCursor, "abc")
        XCTAssertTrue(next.items.isEmpty)
    }

    func testDecodesUserProfileCommentAndPurchase() throws {
        let profile = try decode(UserProfile.self, """
        {"id": "u1", "display_name": "Alice", "avatar_url": null, "bio": "",
         "stats": {"followers": 10, "following": 3, "wallpapers": 12, "likes_received": 340},
         "viewer": {"following": false, "is_self": true}, "created_at": "2026-12-16T00:00:00Z"}
        """)
        XCTAssertEqual(profile.stats.likesReceived, 340)
        XCTAssertTrue(profile.viewer.isSelf)

        let comment = try decode(Comment.self, """
        {"id": "c1", "wallpaper_id": "w1", "parent_id": null, "body": "好看!",
         "user": {"id": "u1", "display_name": "Alice", "avatar_url": null},
         "created_at": "2026-12-16T00:00:00Z", "can_delete": true}
        """)
        XCTAssertEqual(comment.body, "好看!")
        XCTAssertTrue(comment.canDelete)
        XCTAssertNil(comment.parentId)

        let purchase = try decode(Purchase.self, """
        {"id": "p1", "store": "apple", "product_id": "com.tempforai.wallpaper.tier1", "wallpaper_id": "w1",
         "kind": "wallpaper", "amount_cents": 600, "currency": "CNY", "status": "active",
         "purchased_at": "2026-12-16T00:00:00Z", "expires_at": null}
        """)
        XCTAssertEqual(purchase.store, .apple)
        XCTAssertEqual(purchase.kind, .wallpaper)
        XCTAssertEqual(purchase.status, .active)
        XCTAssertEqual(purchase.wallpaperId, "w1")
    }

    func testDecodesStoreProductsDownloadAndEarnings() throws {
        let products = try decode(StoreProducts.self, """
        {"memberships": [{"id": "monthly", "period": "P1M", "apple_product_id": "com.tempforai.wallpaper.member.monthly",
                          "google_product_id": "member_monthly", "amount_cents": 1200, "currency": "CNY"}],
         "tiers": [{"id": "tier1", "apple_product_id": "com.tempforai.wallpaper.tier1",
                    "google_product_id": "wallpaper_tier1", "amount_cents": 600, "currency": "CNY"}],
         "mock_enabled": true}
        """)
        XCTAssertEqual(products.memberships.first?.appleProductId, "com.tempforai.wallpaper.member.monthly")
        XCTAssertEqual(products.tiers.first?.amountCents, 600)
        XCTAssertTrue(products.mockEnabled)
        XCTAssertEqual(products.allAppleProductIds.count, 2)

        let download = try decode(DownloadResponse.self, """
        {"assets": [{"role": "live_photo_video", "url": "https://signed", "content_type": "video/quicktime",
                     "width": 1080, "height": 1920, "size_bytes": 123456, "duration_ms": 3000}],
         "expires_at": "2026-12-16T00:10:00Z"}
        """)
        XCTAssertEqual(download.assets.first?.role, .livePhotoVideo)
        XCTAssertEqual(download.assets.first?.sizeBytes, 123_456)

        let earnings = try decode(Earnings.self, """
        {"currency": "CNY", "pending_cents": 120, "paid_cents": 3400,
         "entries": {"items": [{"id": "l1", "source": "membership_pool", "wallpaper_id": null, "gross_cents": 1000,
                                "store_fee_cents": 150, "platform_fee_cents": 255, "creator_cents": 595,
                                "status": "pending", "created_at": "2026-12-16T00:00:00Z"}],
                     "next_cursor": null}}
        """)
        XCTAssertEqual(earnings.pendingCents, 120)
        XCTAssertEqual(earnings.entries.items.first?.creatorCents, 595)
        XCTAssertEqual(earnings.entries.items.first?.source, "membership_pool")
    }

    func testDecodesUploadTicketHeadersVerbatim() throws {
        let ticket = try decode(UploadTicket.self, """
        {"key": "uploads/k", "upload_url": "https://s3/put", "method": "PUT",
         "headers": {"Content-Type": "image/jpeg"}, "expires_at": "2026-12-16T00:10:00Z"}
        """)
        XCTAssertEqual(ticket.headers["Content-Type"], "image/jpeg")
        XCTAssertEqual(ticket.uploadUrl, "https://s3/put")
    }

    func testEncodesRequestsInSnakeCase() throws {
        let request = CreateWallpaperRequest(
            title: "Aurora", description: "", kind: .still, categoryId: "c1", tags: ["ocean"],
            access: .paid, priceTier: "tier1",
            assets: [AssetInput(role: .livePhotoImage, key: "k", contentType: "image/jpeg", width: 10, height: 20, sizeBytes: 30)]
        )
        let data = try JSONCoding.makeEncoder().encode(request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["kind"] as? String, "static")
        XCTAssertEqual(object["category_id"] as? String, "c1")
        XCTAssertEqual(object["price_tier"] as? String, "tier1")
        let asset = try XCTUnwrap((object["assets"] as? [[String: Any]])?.first)
        XCTAssertEqual(asset["role"] as? String, "live_photo_image")
        XCTAssertEqual(asset["content_type"] as? String, "image/jpeg")
        XCTAssertEqual(asset["size_bytes"] as? Int, 30)
        XCTAssertNil(asset["duration_ms"])
    }

    func testRFC3339Parsing() {
        XCTAssertNotNil(RFC3339.parse("2026-12-16T00:00:00Z"))
        XCTAssertNotNil(RFC3339.parse("2026-12-16T00:00:00.5Z"))
        XCTAssertNotNil(RFC3339.parse("2026-12-16T08:00:00+08:00"))
        XCTAssertNotNil(RFC3339.parse("2026-12-16T00:00:00.123456789Z"))
        XCTAssertNil(RFC3339.parse("yesterday"))
        XCTAssertEqual(RFC3339.normalizeFraction("2026-12-16T00:00:00.123456789Z"), "2026-12-16T00:00:00.123Z")
        XCTAssertEqual(RFC3339.normalizeFraction("2026-12-16T00:00:00.5+08:00"), "2026-12-16T00:00:00.500+08:00")

        let a = RFC3339.parse("2026-12-16T08:00:00+08:00")
        let b = RFC3339.parse("2026-12-16T00:00:00Z")
        XCTAssertEqual(a, b)
    }

    func testFormatters() {
        XCTAssertEqual(Formatters.count(999), "999")
        XCTAssertEqual(Formatters.count(12_300), "1.2万")
        XCTAssertEqual(Formatters.e164Phone("138 0000 0000"), "+8613800000000")
        XCTAssertEqual(Formatters.e164Phone("+14155550123"), "+14155550123")
        XCTAssertNil(Formatters.e164Phone("12345"))
        XCTAssertTrue(Formatters.isValidEmail("a@example.com"))
        XCTAssertFalse(Formatters.isValidEmail("a@b"))
    }
}
