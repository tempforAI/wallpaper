package com.tempforai.wallpaper.ui.search

import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.data.model.TagCount
import com.tempforai.wallpaper.data.model.UserProfile
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.paging.Paginator
import com.tempforai.wallpaper.data.paging.PagingState
import com.tempforai.wallpaper.data.repo.WallpaperRepository
import com.tempforai.wallpaper.ui.common.BaseViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

enum class SearchTab { WALLPAPERS, USERS }

class SearchViewModel(
    private val repository: () -> WallpaperRepository,
    private val isLoggedIn: () -> Boolean,
) : BaseViewModel() {

    private val _query = MutableStateFlow("")
    val query: StateFlow<String> = _query.asStateFlow()

    /** The query the current results belong to (blank = show suggestions). */
    private val _submitted = MutableStateFlow("")
    val submitted: StateFlow<String> = _submitted.asStateFlow()

    private val _tab = MutableStateFlow(SearchTab.WALLPAPERS)
    val tab: StateFlow<SearchTab> = _tab.asStateFlow()

    private val _kind = MutableStateFlow<WallpaperKind?>(null)
    val kind: StateFlow<WallpaperKind?> = _kind.asStateFlow()

    private val _tags = MutableStateFlow<List<TagCount>>(emptyList())
    val tags: StateFlow<List<TagCount>> = _tags.asStateFlow()

    private val wallpaperPaginator = Paginator<Wallpaper>(viewModelScope, { it.id }, ::showError) { cursor ->
        repository().search(_submitted.value, _kind.value, cursor)
    }
    val wallpapers: StateFlow<PagingState<Wallpaper>> = wallpaperPaginator.state

    private val userPaginator = Paginator<UserProfile>(viewModelScope, { it.id }, ::showError) { cursor ->
        repository().searchUsers(_submitted.value, cursor)
    }
    val users: StateFlow<PagingState<UserProfile>> = userPaginator.state

    private var debounceJob: Job? = null

    init {
        viewModelScope.launch {
            try {
                _tags.value = repository().popularTags(20)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Suggestions are optional.
            }
        }
    }

    fun onQueryChange(value: String) {
        _query.value = value
        debounceJob?.cancel()
        debounceJob = viewModelScope.launch {
            delay(DEBOUNCE_MS)
            submit()
        }
    }

    fun submit() {
        debounceJob?.cancel()
        val q = _query.value.trim()
        if (q == _submitted.value && wallpapers.value.loadedOnce) return
        _submitted.value = q
        if (q.isEmpty()) return
        wallpaperPaginator.refresh(clearItems = true)
        userPaginator.refresh(clearItems = true)
    }

    fun selectTab(tab: SearchTab) {
        _tab.value = tab
    }

    fun setKind(kind: WallpaperKind?) {
        if (_kind.value == kind) return
        _kind.value = kind
        if (_submitted.value.isNotEmpty()) wallpaperPaginator.refresh(clearItems = true)
    }

    fun loadMoreWallpapers() = wallpaperPaginator.loadMore()
    fun retryWallpapers() = wallpaperPaginator.retry()
    fun loadMoreUsers() = userPaginator.loadMore()
    fun retryUsers() = userPaginator.retry()

    fun toggleFollow(user: UserProfile, onRequireLogin: () -> Unit) {
        if (!isLoggedIn()) {
            onRequireLogin()
            return
        }
        val target = !user.viewer.following
        userPaginator.updateItems { list ->
            list.map { if (it.id == user.id) it.copy(viewer = it.viewer.copy(following = target)) else it }
        }
        viewModelScope.launch {
            try {
                val res = repository().setFollowing(user.id, target)
                userPaginator.updateItems { list ->
                    list.map {
                        if (it.id == user.id) {
                            it.copy(viewer = it.viewer.copy(following = res.following), stats = it.stats.copy(followers = res.followers))
                        } else {
                            it
                        }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                userPaginator.updateItems { list ->
                    list.map { if (it.id == user.id) it.copy(viewer = it.viewer.copy(following = !target)) else it }
                }
                showError(e)
            }
        }
    }

    private companion object {
        const val DEBOUNCE_MS = 400L
    }
}
