package com.tempforai.wallpaper.data.mock

import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.InMemoryTokenStore
import com.tempforai.wallpaper.data.model.AccessLevel
import com.tempforai.wallpaper.data.repo.FeedQuery
import com.tempforai.wallpaper.data.repo.FeedTab
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class MockWallpaperRepositoryTest {

    private val tokens = InMemoryTokenStore()
    private val repo = MockWallpaperRepository(tokens, latencyMs = 0, pageSize = 12)

    private suspend fun signIn() {
        val auth = repo.verifyPhone("+8613800000000", "123456")
        tokens.save(auth.accessToken, auth.refreshToken)
    }

    @Test
    fun hasDemoCatalogue() = runTest {
        assertEquals(8, repo.categories().size)
        assertTrue(repo.isMock)
        assertTrue(repo.popularTags().isNotEmpty())
    }

    @Test
    fun feedPagesThroughAllWallpapers() = runTest {
        val first = repo.feed(FeedQuery(tab = FeedTab.LATEST), null)
        assertEquals(12, first.items.size)
        val cursor = requireNotNull(first.nextCursor)
        val second = repo.feed(FeedQuery(tab = FeedTab.LATEST), cursor)
        assertEquals(12, second.items.size)
        assertNull(second.nextCursor)
        assertEquals(24, (first.items + second.items).map { it.id }.toSet().size)
    }

    @Test
    fun followingTabRequiresLogin() = runTest {
        try {
            repo.feed(FeedQuery(tab = FeedTab.FOLLOWING), null)
            fail("expected 401")
        } catch (e: ApiException) {
            assertTrue(e.isUnauthorized)
        }
        signIn()
        repo.feed(FeedQuery(tab = FeedTab.FOLLOWING), null)
    }

    @Test
    fun likeToggleUpdatesCountsIdempotently() = runTest {
        signIn()
        val w = repo.feed(FeedQuery(tab = FeedTab.LATEST), null).items.first()
        val before = repo.wallpaper(w.id).stats.likes

        val liked = repo.setLiked(w.id, true)
        assertTrue(liked.liked)
        assertEquals(before + 1, liked.likes)
        assertEquals(before + 1, repo.setLiked(w.id, true).likes)
        assertTrue(repo.wallpaper(w.id).viewer.liked)

        val unliked = repo.setLiked(w.id, false)
        assertFalse(unliked.liked)
        assertEquals(before, unliked.likes)
        assertFalse(repo.wallpaper(w.id).viewer.liked)
    }

    @Test
    fun likeRequiresLogin() = runTest {
        val w = repo.feed(FeedQuery(), null).items.first()
        try {
            repo.setLiked(w.id, true)
            fail("expected 401")
        } catch (e: ApiException) {
            assertEquals(401, e.httpStatus)
        }
    }

    @Test
    fun paidDownloadNeedsPurchase() = runTest {
        signIn()
        val paid = repo.feed(FeedQuery(tab = FeedTab.LATEST, access = AccessLevel.PAID), null).items.first()
        try {
            repo.download(paid.id)
            fail("expected 402")
        } catch (e: ApiException) {
            assertTrue(e.isPaymentRequired)
        }
        val tier = requireNotNull(paid.price).googleProductId ?: "wallpaper_${paid.price?.tier}"
        repo.mockPurchase(tier, paid.id)
        assertTrue(repo.download(paid.id).assets.isNotEmpty())
    }
}
