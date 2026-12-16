package com.tempforai.wallpaper.ui.settings

import android.content.Context
import androidx.lifecycle.viewModelScope
import coil.annotation.ExperimentalCoilApi
import coil.imageLoader
import com.tempforai.wallpaper.AppContainer
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.api.ApiClient
import com.tempforai.wallpaper.ui.common.BaseViewModel
import com.tempforai.wallpaper.ui.common.UiText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

data class SettingsState(
    val serverInput: String = "",
    val testing: Boolean = false,
    val testResult: Boolean? = null,
    val busy: Boolean = false,
)

sealed interface SettingsEvent {
    /** The backend changed; the UI restarts the activity so no screen keeps old data. */
    data object Restart : SettingsEvent
    data object SignedOut : SettingsEvent
}

class SettingsViewModel(private val container: AppContainer) : BaseViewModel() {

    val loggedIn = container.session.loggedIn
    val serverUrl = container.serverUrl
    val isMock = container.isMock

    private val _state = MutableStateFlow(SettingsState(serverInput = container.serverUrl.value.orEmpty()))
    val state: StateFlow<SettingsState> = _state.asStateFlow()

    private val _events = Channel<SettingsEvent>(Channel.BUFFERED)
    val events: Flow<SettingsEvent> = _events.receiveAsFlow()

    fun setServerInput(value: String) = _state.update { it.copy(serverInput = value.trim(), testResult = null) }

    fun testServer() {
        val url = _state.value.serverInput
        if (!ApiClient.isValidServerUrl(url)) {
            showMessage(UiText.Res(R.string.err_server_url))
            return
        }
        _state.update { it.copy(testing = true, testResult = null) }
        viewModelScope.launch {
            val ok = try {
                container.testServer(url)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                false
            }
            _state.update { it.copy(testing = false, testResult = ok) }
        }
    }

    fun saveServer() {
        val url = _state.value.serverInput
        if (url.isNotEmpty() && !ApiClient.isValidServerUrl(url)) {
            showMessage(UiText.Res(R.string.err_server_url))
            return
        }
        switchServer(url.ifEmpty { null })
    }

    fun useDemo() {
        _state.update { it.copy(serverInput = "") }
        switchServer(null)
    }

    private fun switchServer(url: String?) {
        if (_state.value.busy) return
        _state.update { it.copy(busy = true) }
        viewModelScope.launch {
            try {
                container.changeServer(url)
                _events.send(SettingsEvent.Restart)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                showError(e)
            } finally {
                _state.update { it.copy(busy = false) }
            }
        }
    }

    @OptIn(ExperimentalCoilApi::class)
    fun clearCache(context: Context) {
        val appContext = context.applicationContext
        viewModelScope.launch {
            val loader = appContext.imageLoader
            loader.memoryCache?.clear()
            withContext(Dispatchers.IO) {
                loader.diskCache?.clear()
                // Everything else in cacheDir (shared images, temporary video downloads) is disposable.
                appContext.cacheDir.listFiles()?.forEach { file ->
                    if (file.name != IMAGE_CACHE_DIR) deleteRecursively(file)
                }
            }
            showMessage(UiText.Res(R.string.msg_cache_cleared))
        }
    }

    private fun deleteRecursively(file: File) {
        runCatching { file.deleteRecursively() }
    }

    fun logout() {
        if (_state.value.busy) return
        _state.update { it.copy(busy = true) }
        viewModelScope.launch {
            try {
                container.logout()
                showMessage(UiText.Res(R.string.msg_logged_out))
                _events.send(SettingsEvent.SignedOut)
            } finally {
                _state.update { it.copy(busy = false) }
            }
        }
    }

    fun deleteAccount() {
        if (_state.value.busy) return
        _state.update { it.copy(busy = true) }
        viewModelScope.launch {
            try {
                container.repository.deleteAccount()
                container.session.clear()
                showMessage(UiText.Res(R.string.msg_account_deleted))
                _events.send(SettingsEvent.SignedOut)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                showError(e)
            } finally {
                _state.update { it.copy(busy = false) }
            }
        }
    }

    private companion object {
        /** Coil's default disk cache folder, cleared through its own API above. */
        const val IMAGE_CACHE_DIR = "image_cache"
    }
}
