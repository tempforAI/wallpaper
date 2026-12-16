package com.tempforai.wallpaper.data.api

import com.tempforai.wallpaper.data.repo.FeedQuery
import com.tempforai.wallpaper.data.repo.FeedTab
import com.tempforai.wallpaper.data.repo.RemoteWallpaperRepository
import com.tempforai.wallpaper.data.model.WallpaperKind
import kotlinx.coroutines.test.runTest
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

class RemoteApiTest {

    private lateinit var server: MockWebServer
    private lateinit var tokens: InMemoryTokenStore
    private var expiredCalls = 0

    private val meJson = """{"id":"u1","display_name":"Alice","role":"user","membership":{"active":false}}"""

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
        tokens = InMemoryTokenStore("old-access", "r1")
        expiredCalls = 0
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    private fun repository(): RemoteWallpaperRepository {
        val client = ApiClient(
            serverUrl = server.url("/v1/").toString(),
            tokenStore = tokens,
            onSessionExpired = { expiredCalls++ },
        )
        return RemoteWallpaperRepository(client)
    }

    private fun json(code: Int, body: String) = MockResponse()
        .setResponseCode(code)
        .setHeader("Content-Type", "application/json")
        .setBody(body)

    @Test
    fun feedUsesContractPathAndQuery() = runTest {
        server.enqueue(json(200, """{"items":[{"id":"w1","kind":"live"}],"next_cursor":"c2"}"""))
        val page = repository().feed(FeedQuery(tab = FeedTab.POPULAR, category = "nature", kind = WallpaperKind.LIVE), "c1")

        assertEquals("w1", page.items.single().id)
        assertEquals("c2", page.nextCursor)
        val request = server.takeRequest(1, TimeUnit.SECONDS)!!
        val url = request.requestUrl!!
        assertEquals("/v1/feed", url.encodedPath)
        assertEquals("popular", url.queryParameter("tab"))
        assertEquals("nature", url.queryParameter("category"))
        assertEquals("live", url.queryParameter("kind"))
        assertEquals("c1", url.queryParameter("cursor"))
        assertNull(url.queryParameter("tag"))
        assertEquals("Bearer old-access", request.getHeader("Authorization"))
    }

    @Test
    fun errorBodyIsDecoded() = runTest {
        server.enqueue(json(402, """{"error":{"code":"payment_required","message":"buy first"}}"""))
        try {
            repository().download("w1")
            fail("expected ApiException")
        } catch (e: ApiException) {
            assertEquals(402, e.httpStatus)
            assertEquals(ErrorCodes.PAYMENT_REQUIRED, e.code)
            assertEquals("buy first", e.message)
            assertTrue(e.isPaymentRequired)
        }
        assertEquals("/v1/wallpapers/w1/download", server.takeRequest().path)
    }

    @Test
    fun errorWithoutBodyFallsBackToStatusCode() = runTest {
        server.enqueue(MockResponse().setResponseCode(404))
        try {
            repository().deleteComment("c9")
            fail("expected ApiException")
        } catch (e: ApiException) {
            assertEquals(ErrorCodes.NOT_FOUND, e.code)
        }
        val request = server.takeRequest()
        assertEquals("DELETE", request.method)
        assertEquals("/v1/comments/c9", request.path)
    }

    @Test
    fun noContentResponsesSucceed() = runTest {
        server.enqueue(MockResponse().setResponseCode(204))
        repository().deleteComment("c1")
        assertEquals("DELETE", server.takeRequest().method)
    }

    @Test
    fun unauthorizedRefreshesOnceAndRetries() = runTest {
        server.enqueue(json(401, """{"error":{"code":"unauthorized","message":"expired"}}"""))
        server.enqueue(json(200, """{"access_token":"new-access","refresh_token":"r2","expires_in":3600,"user":$meJson}"""))
        server.enqueue(json(200, meJson))

        val me = repository().me()

        assertEquals("Alice", me.displayName)
        val first = server.takeRequest()
        assertEquals("/v1/me", first.path)
        assertEquals("Bearer old-access", first.getHeader("Authorization"))
        val refresh = server.takeRequest()
        assertEquals("/v1/auth/refresh", refresh.path)
        assertEquals("POST", refresh.method)
        assertTrue(refresh.body.readUtf8().contains("\"refresh_token\":\"r1\""))
        val retry = server.takeRequest()
        assertEquals("/v1/me", retry.path)
        assertEquals("Bearer new-access", retry.getHeader("Authorization"))
        assertEquals("new-access", tokens.accessToken)
        assertEquals("r2", tokens.refreshToken)
        assertEquals(0, expiredCalls)
    }

    @Test
    fun failedRefreshExpiresSession() = runTest {
        server.enqueue(json(401, """{"error":{"code":"unauthorized","message":"expired"}}"""))
        server.enqueue(json(401, """{"error":{"code":"unauthorized","message":"bad refresh"}}"""))

        try {
            repository().me()
            fail("expected ApiException")
        } catch (e: ApiException) {
            assertTrue(e.isUnauthorized)
        }
        assertEquals(2, server.requestCount)
        assertEquals(1, expiredCalls)
        assertNull(tokens.accessToken)
    }

    @Test
    fun healthCheckUsesRootPath() = runTest {
        server.enqueue(json(200, """{"status":"ok"}"""))
        assertTrue(repository().healthCheck())
        assertEquals("/healthz", server.takeRequest().path)
    }

    @Test
    fun normalizesServerUrls() {
        assertEquals("http://10.0.2.2:8080/", ApiClient.normalizeServerUrl("10.0.2.2:8080"))
        assertEquals("https://api.example.com/", ApiClient.normalizeServerUrl("https://api.example.com/v1/"))
        assertEquals("https://api.example.com/", ApiClient.normalizeServerUrl(" https://api.example.com/ "))
        assertTrue(ApiClient.isValidServerUrl("http://localhost:8080"))
        assertTrue(!ApiClient.isValidServerUrl(""))
    }
}
