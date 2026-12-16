package com.tempforai.wallpaper.data.api

import com.tempforai.wallpaper.data.model.AuthResponse
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.logging.HttpLoggingInterceptor
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory

/**
 * Builds the Retrofit [WallpaperApi] for a server root such as `http://10.0.2.2:8080`.
 * A trailing `/v1` or `/` in the user supplied URL is tolerated.
 */
class ApiClient(
    serverUrl: String,
    private val tokenStore: TokenStore,
    onSessionExpired: () -> Unit,
    onTokensRefreshed: (AuthResponse) -> Unit = {},
    baseClient: OkHttpClient = OkHttpClient(),
    enableLogging: Boolean = false,
) {
    val baseUrl: HttpUrl = normalizeServerUrl(serverUrl).toHttpUrl()

    /** Client without auth, used for refresh calls and presigned uploads/downloads. */
    val plainClient: OkHttpClient = baseClient.newBuilder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .writeTimeout(120, TimeUnit.SECONDS)
        .build()

    val apiClient: OkHttpClient = plainClient.newBuilder()
        .addInterceptor(AuthInterceptor(baseUrl, tokenStore))
        .authenticator(
            TokenAuthenticator(baseUrl, tokenStore, plainClient, onSessionExpired, onTokensRefreshed),
        )
        .apply {
            if (enableLogging) {
                addInterceptor(
                    HttpLoggingInterceptor().apply {
                        level = HttpLoggingInterceptor.Level.BASIC
                        redactHeader(AuthInterceptor.HEADER)
                    },
                )
            }
        }
        .build()

    val api: WallpaperApi = Retrofit.Builder()
        .baseUrl(baseUrl)
        .client(apiClient)
        .addConverterFactory(ApiJson.asConverterFactory("application/json; charset=UTF-8".toMediaType()))
        .build()
        .create(WallpaperApi::class.java)

    companion object {
        /** Returns e.g. `https://host:8080/` from `https://host:8080/v1/`. */
        fun normalizeServerUrl(input: String): String {
            var url = input.trim()
            if (!url.startsWith("http://") && !url.startsWith("https://")) url = "http://$url"
            url = url.trimEnd('/')
            if (url.endsWith("/v1")) url = url.removeSuffix("/v1")
            return "$url/"
        }

        fun isValidServerUrl(input: String): Boolean =
            runCatching { normalizeServerUrl(input).toHttpUrl() }.isSuccess && input.isNotBlank()
    }
}
