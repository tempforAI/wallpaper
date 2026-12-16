package com.tempforai.wallpaper.data.paging

import com.tempforai.wallpaper.data.model.Page
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class PagingState<T>(
    val items: List<T> = emptyList(),
    val nextCursor: String? = null,
    val isLoading: Boolean = false,
    val isRefreshing: Boolean = false,
    val endReached: Boolean = false,
    val loadedOnce: Boolean = false,
    val error: Throwable? = null,
) {
    val isEmpty: Boolean get() = loadedOnce && !isLoading && items.isEmpty() && error == null
    val isInitialLoading: Boolean get() = isLoading && items.isEmpty()
}

/**
 * Cursor based pager on top of `{"items": [...], "next_cursor": ...}` pages.
 * A refresh cancels any in-flight request; results of stale requests are dropped.
 *
 * Errors are always stored in [PagingState.error] (rendered by the list footer); [onError] is
 * additionally invoked when content is already on screen, so the UI can show a snackbar.
 */
class Paginator<T>(
    private val scope: CoroutineScope,
    private val keyOf: (T) -> Any,
    private val onError: (Throwable) -> Unit = {},
    private val load: suspend (cursor: String?) -> Page<T>,
) {
    private val _state = MutableStateFlow(PagingState<T>())
    val state: StateFlow<PagingState<T>> = _state.asStateFlow()

    private var job: Job? = null
    private var generation = 0

    /**
     * Reloads from the first page. [userInitiated] shows the pull-to-refresh indicator;
     * [clearItems] drops the current items first (used when the query itself changed).
     */
    fun refresh(userInitiated: Boolean = false, clearItems: Boolean = false) {
        job?.cancel()
        val gen = ++generation
        _state.update {
            if (clearItems) {
                PagingState(isLoading = true, isRefreshing = userInitiated)
            } else {
                it.copy(isLoading = true, isRefreshing = userInitiated, error = null)
            }
        }
        job = scope.launch {
            try {
                val page = load(null)
                if (gen != generation) return@launch
                _state.value = PagingState(
                    items = page.items.distinctBy(keyOf),
                    nextCursor = page.nextCursor,
                    endReached = page.nextCursor.isNullOrEmpty(),
                    loadedOnce = true,
                )
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (gen != generation) return@launch
                val hadItems = _state.value.items.isNotEmpty()
                _state.update { it.copy(isLoading = false, isRefreshing = false, loadedOnce = true, error = e) }
                if (hadItems) onError(e)
            }
        }
    }

    /** Loads the next page if there is one and nothing is loading. Errors stop auto-paging until [retry]. */
    fun loadMore() {
        val current = _state.value
        if (!current.loadedOnce) {
            if (!current.isLoading) refresh()
            return
        }
        if (current.isLoading || current.endReached || current.error != null) return
        val cursor = current.nextCursor ?: return
        val gen = generation
        _state.update { it.copy(isLoading = true) }
        job = scope.launch {
            try {
                val page = load(cursor)
                if (gen != generation) return@launch
                _state.update { state ->
                    val known = state.items.map(keyOf).toHashSet()
                    state.copy(
                        items = state.items + page.items.filter { keyOf(it) !in known },
                        nextCursor = page.nextCursor,
                        endReached = page.nextCursor.isNullOrEmpty(),
                        isLoading = false,
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (gen != generation) return@launch
                _state.update { it.copy(isLoading = false, error = e) }
                onError(e)
            }
        }
    }

    fun retry() {
        val current = _state.value
        if (!current.loadedOnce || current.items.isEmpty()) {
            refresh()
        } else {
            _state.update { it.copy(error = null) }
            loadMore()
        }
    }

    /** Local edits (optimistic updates, removals) without reloading. */
    fun updateItems(transform: (List<T>) -> List<T>) {
        _state.update { it.copy(items = transform(it.items)) }
    }
}
