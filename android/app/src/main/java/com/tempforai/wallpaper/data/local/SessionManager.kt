package com.tempforai.wallpaper.data.local

import com.tempforai.wallpaper.data.api.TokenStore
import com.tempforai.wallpaper.data.model.AuthResponse
import com.tempforai.wallpaper.data.model.Me
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow

/** Current signed-in user. `loggedIn` is true as soon as tokens exist, `me` once /v1/me loaded. */
class SessionManager(private val tokenStore: TokenStore) {

    private val _me = MutableStateFlow<Me?>(null)
    val me: StateFlow<Me?> = _me.asStateFlow()

    private val _loggedIn = MutableStateFlow(!tokenStore.accessToken.isNullOrEmpty())
    val loggedIn: StateFlow<Boolean> = _loggedIn.asStateFlow()

    private val _expired = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    /** Emits when a refresh failed and the user was signed out. */
    val expired: SharedFlow<Unit> = _expired.asSharedFlow()

    val isLoggedIn: Boolean get() = !tokenStore.accessToken.isNullOrEmpty()

    val userId: String? get() = _me.value?.id

    fun syncFromTokens() {
        _loggedIn.value = isLoggedIn
    }

    fun onAuthenticated(auth: AuthResponse) {
        tokenStore.save(auth.accessToken, auth.refreshToken)
        _me.value = auth.user
        _loggedIn.value = true
    }

    fun updateMe(me: Me) {
        if (isLoggedIn) _me.value = me
    }

    /** Called from the OkHttp authenticator thread after the refresh token was rejected. */
    fun onExpired() {
        _me.value = null
        _loggedIn.value = false
        _expired.tryEmit(Unit)
    }

    fun clear() {
        tokenStore.clear()
        _me.value = null
        _loggedIn.value = false
    }
}
