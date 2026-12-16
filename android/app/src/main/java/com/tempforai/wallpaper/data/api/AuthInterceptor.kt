package com.tempforai.wallpaper.data.api

import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.Response

/**
 * Adds `Authorization: Bearer <token>` to requests that go to our own API host.
 * Requests to other hosts (presigned storage URLs) never get the token.
 */
class AuthInterceptor(
    private val baseUrl: HttpUrl,
    private val tokenStore: TokenStore,
) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val token = tokenStore.accessToken
        if (token.isNullOrEmpty() || !isApiHost(request.url) || request.header(HEADER) != null) {
            return chain.proceed(request)
        }
        return chain.proceed(
            request.newBuilder().header(HEADER, "Bearer $token").build(),
        )
    }

    private fun isApiHost(url: HttpUrl): Boolean =
        url.host == baseUrl.host && url.port == baseUrl.port

    companion object {
        const val HEADER = "Authorization"
    }
}
