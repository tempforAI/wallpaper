package com.tempforai.wallpaper.ui.category

import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.data.model.Category
import com.tempforai.wallpaper.data.model.TagCount
import com.tempforai.wallpaper.data.repo.WallpaperRepository
import com.tempforai.wallpaper.ui.common.BaseViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class CategoriesUiState(
    val categories: List<Category> = emptyList(),
    val tags: List<TagCount> = emptyList(),
    val loading: Boolean = true,
    val error: Throwable? = null,
)

class CategoriesViewModel(private val repository: () -> WallpaperRepository) : BaseViewModel() {

    private val _state = MutableStateFlow(CategoriesUiState())
    val state: StateFlow<CategoriesUiState> = _state.asStateFlow()

    init {
        load()
    }

    fun load() {
        _state.update { it.copy(loading = true, error = null) }
        viewModelScope.launch {
            try {
                val repo = repository()
                val categories = async { repo.categories() }
                val tags = async { repo.popularTags(30) }
                _state.value = CategoriesUiState(categories = categories.await(), tags = tags.await(), loading = false)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(loading = false, error = e) }
            }
        }
    }
}
