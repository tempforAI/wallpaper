package com.tempforai.wallpaper.data.model

import com.tempforai.wallpaper.data.api.ApiJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Samples copied from docs/api.md (placeholders replaced with concrete values). */
class ModelDecodingTest {

    private val userSummary = """{"id": "u1", "display_name": "Alice", "avatar_url": null}"""

    private val wallpaperJson = """
        {
          "id": "w1",
          "title": "Aurora",
          "description": "",
          "kind": "static",
          "status": "approved",
          "reject_reason": null,
          "access": "paid",
          "price": {"tier": "tier1", "amount_cents": 600, "currency": "CNY",
                    "apple_product_id": "com.tempforai.wallpaper.tier1", "google_product_id": "wallpaper_tier1"},
          "width": 3840, "height": 2160, "duration_ms": null,
          "thumbnail_url": "https://cdn/t.jpg", "preview_url": "https://cdn/p.jpg", "preview_video_url": null,
          "category": {"id": "c1", "slug": "nature", "name": "自然", "cover_url": null},
          "tags": ["ocean", "4k"],
          "creator": $userSummary,
          "stats": {"likes": 1, "favorites": 2, "comments": 3, "downloads": 4},
          "viewer": {"liked": false, "favorited": false, "owned": false, "entitled": true},
          "created_at": "2026-12-16T00:00:00Z"
        }
    """.trimIndent()

    private val meJson = """
        {
          "id": "u1", "display_name": "Alice", "avatar_url": null, "bio": "",
          "email": "a@example.com", "phone": "+8613800000000", "has_apple": false,
          "role": "user",
          "membership": {"active": true, "expires_at": "2027-01-16T00:00:00Z", "product_id": "member_monthly"},
          "created_at": "2026-12-16T00:00:00Z"
        }
    """.trimIndent()

    @Test
    fun decodesWallpaper() {
        val w = ApiJson.decodeFromString(Wallpaper.serializer(), wallpaperJson)
        assertEquals("w1", w.id)
        assertEquals(WallpaperKind.STATIC, w.kind)
        assertEquals(WallpaperStatus.APPROVED, w.status)
        assertEquals(AccessLevel.PAID, w.access)
        assertEquals(600L, w.price?.amountCents)
        assertEquals("wallpaper_tier1", w.price?.googleProductId)
        assertEquals("nature", w.category?.slug)
        assertEquals(listOf("ocean", "4k"), w.tags)
        assertEquals("Alice", w.creator?.displayName)
        assertEquals(3, w.stats.comments)
        assertTrue(w.viewer.entitled)
        assertNull(w.durationMs)
    }

    @Test
    fun decodesLiveWallpaperAndClampsAspectRatio() {
        val json = """{"id":"w2","kind":"live","status":"pending","access":"membership","width":1080,"height":1920,
            "duration_ms":8000,"preview_video_url":"https://cdn/v.mp4","viewer":{"entitled":false}}"""
        val w = ApiJson.decodeFromString(Wallpaper.serializer(), json)
        assertEquals(WallpaperKind.LIVE, w.kind)
        assertEquals(WallpaperStatus.PENDING, w.status)
        assertEquals(AccessLevel.MEMBERSHIP, w.access)
        assertEquals(8000L, w.durationMs)
        assertEquals(1080f / 1920f, w.aspectRatio, 0.001f)
    }

    @Test
    fun ignoresUnknownKeys() {
        val json = """{"id":"w3","kind":"dynamic","brand_new_field":{"x":1},"viewer":{"liked":true,"extra":1}}"""
        val w = ApiJson.decodeFromString(Wallpaper.serializer(), json)
        assertEquals(WallpaperKind.DYNAMIC, w.kind)
        assertTrue(w.viewer.liked)
    }

    @Test
    fun decodesUserProfile() {
        val json = """
            {
              "id": "u2", "display_name": "Bob", "avatar_url": null, "bio": "hi",
              "stats": {"followers": 10, "following": 3, "wallpapers": 12, "likes_received": 340},
              "viewer": {"following": false, "is_self": false},
              "created_at": "2026-12-16T00:00:00Z"
            }
        """.trimIndent()
        val p = ApiJson.decodeFromString(UserProfile.serializer(), json)
        assertEquals(340, p.stats.likesReceived)
        assertFalse(p.viewer.isSelf)
        assertEquals("Bob", p.toSummary().displayName)
    }

    @Test
    fun decodesAuthResponseWithMe() {
        val json = """{"access_token": "jwt", "refresh_token": "opaque", "expires_in": 3600, "user": $meJson}"""
        val auth = ApiJson.decodeFromString(AuthResponse.serializer(), json)
        assertEquals("jwt", auth.accessToken)
        assertEquals(3600L, auth.expiresIn)
        assertTrue(auth.user.membership.active)
        assertEquals("member_monthly", auth.user.membership.productId)
        assertFalse(auth.user.isAdmin)
    }

    @Test
    fun decodesPagedWallpapers() {
        val json = """{"items": [$wallpaperJson], "next_cursor": "abc"}"""
        val page = ApiJson.decodeFromString(Page.serializer(Wallpaper.serializer()), json)
        assertEquals(1, page.items.size)
        assertEquals("abc", page.nextCursor)

        val last = ApiJson.decodeFromString(Page.serializer(Wallpaper.serializer()), """{"items": [], "next_cursor": null}""")
        assertNull(last.nextCursor)
    }

    @Test
    fun decodesPurchaseCommentAndProducts() {
        val purchase = ApiJson.decodeFromString(
            Purchase.serializer(),
            """{"id": "p1", "store": "google", "product_id": "wallpaper_tier1", "wallpaper_id": "w1",
               "kind": "wallpaper", "amount_cents": 600, "currency": "CNY",
               "status": "active", "purchased_at": "2026-12-16T00:00:00Z", "expires_at": null}""",
        )
        assertEquals("w1", purchase.wallpaperId)
        assertEquals(600L, purchase.amountCents)

        val comment = ApiJson.decodeFromString(
            Comment.serializer(),
            """{"id": "c1", "wallpaper_id": "w1", "parent_id": null, "body": "好看!", "user": $userSummary,
               "created_at": "2026-12-16T00:00:00Z", "can_delete": false}""",
        )
        assertEquals("好看!", comment.body)
        assertNull(comment.parentId)

        val products = ApiJson.decodeFromString(
            StoreProducts.serializer(),
            """{"memberships": [{"id": "monthly", "period": "P1M", "apple_product_id": "com.tempforai.wallpaper.member.monthly",
                                "google_product_id": "member_monthly", "amount_cents": 1200, "currency": "CNY"}],
               "tiers": [{"id": "tier1", "apple_product_id": "com.tempforai.wallpaper.tier1",
                          "google_product_id": "wallpaper_tier1", "amount_cents": 600, "currency": "CNY"}],
               "mock_enabled": false}""",
        )
        assertEquals("member_monthly", products.memberships.single().googleProductId)
        assertEquals("tier1", products.tiers.single().id)
        assertFalse(products.mockEnabled)
    }

    @Test
    fun decodesErrorEnvelope() {
        val env = ApiJson.decodeFromString(
            ApiErrorEnvelope.serializer(),
            """{"error": {"code": "payment_required", "message": "buy it first"}}""",
        )
        assertEquals("payment_required", env.error.code)
        assertEquals("buy it first", env.error.message)
    }

    @Test
    fun encodesRequestsInSnakeCase() {
        val body = ApiJson.encodeToString(
            GooglePurchaseRequest.serializer(),
            GooglePurchaseRequest(productId = "member_monthly", purchaseToken = "tok", wallpaperId = null, subscription = true),
        )
        assertTrue(body, body.contains("\"product_id\":\"member_monthly\""))
        assertTrue(body, body.contains("\"purchase_token\":\"tok\""))
        assertTrue(body, body.contains("\"subscription\":true"))
    }
}
