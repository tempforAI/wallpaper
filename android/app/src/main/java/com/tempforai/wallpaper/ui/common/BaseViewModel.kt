package com.tempforai.wallpaper.ui.common

import androidx.lifecycle.ViewModel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow

/** ViewModel with a one-shot message channel rendered as snackbars. */
abstract class BaseViewModel : ViewModel() {
    private val _messages = Channel<UiText>(Channel.BUFFERED)
    val messages: Flow<UiText> = _messages.receiveAsFlow()

    protected fun showMessage(text: UiText) {
        _messages.trySend(text)
    }

    protected fun showError(error: Throwable) {
        showMessage(error.toUiText())
    }
}
