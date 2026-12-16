package com.tempforai.wallpaper.data.api

/** Holds the current access/refresh tokens. Implementations must be thread safe. */
interface TokenStore {
    val accessToken: String?
    val refreshToken: String?
    fun save(accessToken: String, refreshToken: String)
    fun clear()
}

class InMemoryTokenStore(
    access: String? = null,
    refresh: String? = null,
) : TokenStore {
    @Volatile override var accessToken: String? = access
        private set

    @Volatile override var refreshToken: String? = refresh
        private set

    @Synchronized
    override fun save(accessToken: String, refreshToken: String) {
        this.accessToken = accessToken
        this.refreshToken = refreshToken
    }

    @Synchronized
    override fun clear() {
        accessToken = null
        refreshToken = null
    }
}
