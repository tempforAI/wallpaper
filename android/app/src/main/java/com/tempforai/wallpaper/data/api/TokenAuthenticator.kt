package com.tempforai.wallpaper.data.api

import com.tempforai.wallpaper.data.model.AuthResponse
import com.tempforai.wallpaper.data.model.RefreshRequest
import okhttp3.Authenticator
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.Route

/**
 * On a 401 from our API, refreshes the access token once (POST /v1/auth/refresh) and retries
 * the original request. If refreshing fails, the session is cleared and [onSessionExpired]
 * is invoked so the UI can ask the user to sign in again.
 *
 * [refreshClient] must NOT have this authenticator installed (avoids recursion).
 */
class TokenAuthenticator(
    private val baseUrl: HttpUrl,
    private val tokenStore: TokenStore,
    private val refreshClient: OkHttpClient,
    private val onSessionExpired: () -> Unit,
    private val onTokensRefreshed: (AuthResponse) -> Unit = {},
) : Authenticator {

    private val lock = Any()

    override fun authenticate(route: Route?, response: Response): Request? {
        val request = response.request
        // Only handle our own API, never the auth endpoints themselves.
        if (request.url.host != baseUrl.host || request.url.encodedPath.contains("/v1/auth/")) return null
        // Retry at most once.
        if (response.priorResponse != null) return null

        val sentToken = request.header(AuthInterceptor.HEADER)?.removePrefix("Bearer ")?.trim()
            ?: return null

        synchronized(lock) {
            val current = tokenStore.accessToken
            // Another request already refreshed the token while we waited.
            if (!current.isNullOrEmpty() && current != sentToken) {
                return request.newBuilder().header(AuthInterceptor.HEADER, "Bearer $current").build()
            }
            val refresh = tokenStore.refreshToken
            if (refresh.isNullOrEmpty()) {
                expire()
                return null
            }
            val refreshed = runCatching { requestRefresh(refresh) }.getOrNull()
            if (refreshed == null) {
                expire()
                return null
            }
            tokenStore.save(refreshed.accessToken, refreshed.refreshToken)
            onTokensRefreshed(refreshed)
            return request.newBuilder()
                .header(AuthInterceptor.HEADER, "Bearer ${refreshed.accessToken}")
                .build()
        }
    }

    private fun expire() {
        tokenStore.clear()
        onSessionExpired()
    }

    private fun requestRefresh(refreshToken: String): AuthResponse? {
        val body = ApiJson.encodeToString(RefreshRequest.serializer(), RefreshRequest(refreshToken))
            .toRequestBody(JSON)
        val url = baseUrl.newBuilder().addPathSegments("v1/auth/refresh").build()
        val call = refreshClient.newCall(Request.Builder().url(url).post(body).build())
        call.execute().use { resp ->
            if (!resp.isSuccessful) return null
            val text = resp.body?.string() ?: return null
            return ApiJson.decodeFromString(AuthResponse.serializer(), text)
        }
    }

    private companion object {
        val JSON = "application/json; charset=utf-8".toMediaType()
    }
}
