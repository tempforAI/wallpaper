package com.tempforai.wallpaper.data.local

import com.tempforai.wallpaper.data.api.TokenStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Token store with a synchronous in-memory cache (needed by OkHttp's authenticator thread)
 * that is persisted asynchronously to [AppPreferences].
 */
class PersistentTokenStore(
    private val preferences: AppPreferences,
    private val scope: CoroutineScope,
) : TokenStore {

    @Volatile override var accessToken: String? = null
        private set

    @Volatile override var refreshToken: String? = null
        private set

    private val writeLock = Mutex()

    /** Restores tokens read at startup without writing them back. */
    @Synchronized
    fun restore(access: String?, refresh: String?) {
        accessToken = access
        refreshToken = refresh
    }

    @Synchronized
    override fun save(accessToken: String, refreshToken: String) {
        this.accessToken = accessToken
        this.refreshToken = refreshToken
        persist()
    }

    @Synchronized
    override fun clear() {
        accessToken = null
        refreshToken = null
        persist()
    }

    private fun persist() {
        scope.launch {
            // Always write the latest values so out-of-order launches converge.
            writeLock.withLock { preferences.saveTokens(accessToken, refreshToken) }
        }
    }
}
