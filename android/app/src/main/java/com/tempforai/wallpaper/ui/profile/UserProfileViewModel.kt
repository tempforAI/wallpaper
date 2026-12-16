package com.tempforai.wallpaper.ui.profile

import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.AppContainer
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.model.ReportTarget
import com.tempforai.wallpaper.data.model.UserProfile
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.paging.Paginator
import com.tempforai.wallpaper.data.paging.PagingState
import com.tempforai.wallpaper.ui.common.BaseViewModel
import com.tempforai.wallpaper.ui.common.UiText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

class UserProfileViewModel(
    private val container: AppContainer,
    private val userId: String,
) : BaseViewModel() {

    private val repo get() = container.repository

    private val _profile = MutableStateFlow<UserProfile?>(null)
    val profile: StateFlow<UserProfile?> = _profile.asStateFlow()

    private val _error = MutableStateFlow<Throwable?>(null)
    val error: StateFlow<Throwable?> = _error.asStateFlow()

    private val paginator = Paginator<Wallpaper>(viewModelScope, { it.id }, ::showError) { cursor ->
        repo.userWallpapers(userId, cursor)
    }
    val wallpapers: StateFlow<PagingState<Wallpaper>> = paginator.state

    init {
        load()
    }

    fun load(userInitiated: Boolean = false) {
        _error.value = null
        viewModelScope.launch {
            try {
                _profile.value = repo.user(userId)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _error.value = e
            }
        }
        paginator.refresh(userInitiated)
    }

    fun refresh() {
        load(userInitiated = true)
    }

    fun loadMore() = paginator.loadMore()
    fun retry() = paginator.retry()

    /** Returns false if login is required. */
    fun toggleFollow(): Boolean {
        val p = _profile.value ?: return true
        if (!container.session.isLoggedIn) return false
        val target = !p.viewer.following
        _profile.value = p.copy(
            viewer = p.viewer.copy(following = target),
            stats = p.stats.copy(followers = (p.stats.followers + if (target) 1 else -1).coerceAtLeast(0)),
        )
        viewModelScope.launch {
            try {
                val res = repo.setFollowing(p.id, target)
                _profile.value = _profile.value?.let {
                    it.copy(viewer = it.viewer.copy(following = res.following), stats = it.stats.copy(followers = res.followers))
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _profile.value = p
                showError(e)
            }
        }
        return true
    }

    /** Returns false if login is required. */
    fun report(reason: String): Boolean {
        if (!container.session.isLoggedIn) return false
        viewModelScope.launch {
            try {
                repo.report(ReportTarget.USER, userId, reason)
                showMessage(UiText.Res(R.string.msg_reported))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                showError(e)
            }
        }
        return true
    }
}
