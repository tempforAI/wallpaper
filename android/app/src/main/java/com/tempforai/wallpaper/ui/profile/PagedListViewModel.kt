package com.tempforai.wallpaper.ui.profile

import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.data.model.Page
import com.tempforai.wallpaper.data.paging.Paginator
import com.tempforai.wallpaper.data.paging.PagingState
import com.tempforai.wallpaper.ui.common.BaseViewModel
import kotlinx.coroutines.flow.StateFlow

/** Generic cursor-paged list screen state. */
class PagedListViewModel<T : Any>(
    keyOf: (T) -> Any,
    load: suspend (cursor: String?) -> Page<T>,
) : BaseViewModel() {

    private val paginator = Paginator(viewModelScope, keyOf, ::showError, load)
    val state: StateFlow<PagingState<T>> = paginator.state

    init {
        paginator.refresh()
    }

    fun refresh() = paginator.refresh(userInitiated = true)
    fun loadMore() = paginator.loadMore()
    fun retry() = paginator.retry()
    fun updateItems(transform: (List<T>) -> List<T>) = paginator.updateItems(transform)
}
