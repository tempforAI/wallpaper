package com.tempforai.wallpaper.ui.profile

import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.AppContainer
import com.tempforai.wallpaper.data.model.UserStats
import com.tempforai.wallpaper.ui.common.BaseViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

class MeViewModel(private val container: AppContainer) : BaseViewModel() {

    val me = container.session.me
    val loggedIn = container.session.loggedIn
    val isMock = container.isMock

    private val _stats = MutableStateFlow<UserStats?>(null)
    val stats: StateFlow<UserStats?> = _stats.asStateFlow()

    private var statsJob: Job? = null

    init {
        viewModelScope.launch {
            me.map { it?.id }.distinctUntilChanged().collect { id ->
                _stats.value = null
                if (id != null) loadStats(id)
            }
        }
    }

    /** Called when the screen becomes visible: counts change after likes, uploads, follows. */
    fun refresh() {
        if (!container.session.isLoggedIn) return
        container.refreshMe()
        container.session.userId?.let { loadStats(it) }
    }

    private fun loadStats(id: String) {
        statsJob?.cancel()
        statsJob = viewModelScope.launch {
            try {
                _stats.value = container.repository.user(id).stats
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Stats are decorative; the header still renders without them.
            }
        }
    }
}
