package com.tempforai.wallpaper.ui.feed

import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.data.model.Category
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.paging.Paginator
import com.tempforai.wallpaper.data.paging.PagingState
import com.tempforai.wallpaper.data.repo.FeedQuery
import com.tempforai.wallpaper.data.repo.FeedTab
import com.tempforai.wallpaper.data.repo.WallpaperRepository
import com.tempforai.wallpaper.ui.common.BaseViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

data class FeedFilters(
    val category: String? = null,
    val tag: String? = null,
    val kind: WallpaperKind? = null,
)

/**
 * Feed with tabs (推荐/最新/热门/关注) and category/tag/kind filters, cursor paged.
 * The repository is looked up on every call because Settings can switch backends.
 */
class FeedViewModel(
    private val repository: () -> WallpaperRepository,
    initialFilters: FeedFilters = FeedFilters(),
    initialTab: FeedTab = FeedTab.RECOMMENDED,
    loadCategories: Boolean = true,
) : BaseViewModel() {

    private val _tab = MutableStateFlow(initialTab)
    val tab: StateFlow<FeedTab> = _tab.asStateFlow()

    private val _filters = MutableStateFlow(initialFilters)
    val filters: StateFlow<FeedFilters> = _filters.asStateFlow()

    private val _categories = MutableStateFlow<List<Category>>(emptyList())
    val categories: StateFlow<List<Category>> = _categories.asStateFlow()

    private val paginator = Paginator<Wallpaper>(
        scope = viewModelScope,
        keyOf = { it.id },
        onError = ::showError,
    ) { cursor ->
        val f = _filters.value
        repository().feed(FeedQuery(tab = _tab.value, category = f.category, tag = f.tag, kind = f.kind), cursor)
    }

    val paging: StateFlow<PagingState<Wallpaper>> = paginator.state

    init {
        paginator.refresh()
        if (loadCategories) loadCategories()
    }

    private fun loadCategories() {
        viewModelScope.launch {
            try {
                _categories.value = repository().categories()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Filters are optional; the grid shows its own errors.
            }
        }
    }

    fun selectTab(tab: FeedTab) {
        if (_tab.value == tab) return
        _tab.value = tab
        paginator.refresh(clearItems = true)
    }

    fun setKind(kind: WallpaperKind?) {
        if (_filters.value.kind == kind) return
        _filters.value = _filters.value.copy(kind = kind)
        paginator.refresh(clearItems = true)
    }

    fun setCategory(slug: String?) {
        if (_filters.value.category == slug) return
        _filters.value = _filters.value.copy(category = slug)
        paginator.refresh(clearItems = true)
    }

    fun refresh() = paginator.refresh(userInitiated = true)

    /** Silent reload, e.g. after switching server or signing in. */
    fun reload() = paginator.refresh()

    fun loadMore() = paginator.loadMore()

    fun retry() = paginator.retry()
}
