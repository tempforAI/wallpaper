package com.tempforai.wallpaper.ui.auth

import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.local.SessionManager
import com.tempforai.wallpaper.data.model.AuthResponse
import com.tempforai.wallpaper.data.repo.WallpaperRepository
import com.tempforai.wallpaper.ui.common.BaseViewModel
import com.tempforai.wallpaper.ui.common.UiText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

enum class AuthMode { EMAIL_LOGIN, EMAIL_REGISTER, PHONE }

data class AuthUiState(
    val mode: AuthMode = AuthMode.PHONE,
    val email: String = "",
    val password: String = "",
    val displayName: String = "",
    val phone: String = "",
    val code: String = "",
    val countdown: Int = 0,
    val sendingCode: Boolean = false,
    val submitting: Boolean = false,
    val done: Boolean = false,
)

class AuthViewModel(
    private val repository: () -> WallpaperRepository,
    private val session: SessionManager,
    private val onSignedIn: () -> Unit = {},
) : BaseViewModel() {

    private val _state = MutableStateFlow(AuthUiState())
    val state: StateFlow<AuthUiState> = _state.asStateFlow()

    private var countdownJob: Job? = null

    fun setMode(mode: AuthMode) = _state.update { it.copy(mode = mode) }
    fun setEmail(v: String) = _state.update { it.copy(email = v.trim()) }
    fun setPassword(v: String) = _state.update { it.copy(password = v) }
    fun setDisplayName(v: String) = _state.update { it.copy(displayName = v) }
    fun setPhone(v: String) = _state.update { it.copy(phone = v.filter { c -> c.isDigit() || c == '+' }.take(16)) }
    fun setCode(v: String) = _state.update { it.copy(code = v.filter { c -> c.isDigit() }.take(6)) }

    fun sendCode() {
        val s = _state.value
        if (s.countdown > 0 || s.sendingCode) return
        val phone = normalizePhone(s.phone)
        if (phone == null) {
            showMessage(UiText.Res(R.string.err_phone_invalid))
            return
        }
        _state.update { it.copy(sendingCode = true) }
        viewModelScope.launch {
            try {
                val retryAfter = repository().sendPhoneCode(phone)
                showMessage(UiText.Res(R.string.msg_code_sent))
                startCountdown(retryAfter.coerceIn(1, 600))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                showError(e)
            } finally {
                _state.update { it.copy(sendingCode = false) }
            }
        }
    }

    private fun startCountdown(seconds: Int) {
        countdownJob?.cancel()
        countdownJob = viewModelScope.launch {
            for (remaining in seconds downTo 1) {
                _state.update { it.copy(countdown = remaining) }
                delay(1_000)
            }
            _state.update { it.copy(countdown = 0) }
        }
    }

    fun submit() {
        val s = _state.value
        if (s.submitting) return
        when (s.mode) {
            AuthMode.EMAIL_LOGIN, AuthMode.EMAIL_REGISTER -> {
                if (!EMAIL_REGEX.matches(s.email)) return showMessage(UiText.Res(R.string.err_email_invalid))
                if (s.password.length < MIN_PASSWORD) return showMessage(UiText.Res(R.string.err_password_short))
                if (s.mode == AuthMode.EMAIL_REGISTER && s.displayName.isBlank()) {
                    return showMessage(UiText.Res(R.string.err_name_required))
                }
            }
            AuthMode.PHONE -> {
                if (normalizePhone(s.phone) == null) return showMessage(UiText.Res(R.string.err_phone_invalid))
                if (s.code.length != 6) return showMessage(UiText.Res(R.string.err_code_invalid))
            }
        }
        _state.update { it.copy(submitting = true) }
        viewModelScope.launch {
            try {
                val repo = repository()
                val auth: AuthResponse = when (s.mode) {
                    AuthMode.EMAIL_LOGIN -> repo.loginEmail(s.email, s.password)
                    AuthMode.EMAIL_REGISTER -> repo.registerEmail(s.email, s.password, s.displayName.trim())
                    AuthMode.PHONE -> repo.verifyPhone(normalizePhone(s.phone).orEmpty(), s.code)
                }
                session.onAuthenticated(auth)
                onSignedIn()
                showMessage(UiText.Res(R.string.msg_signed_in))
                _state.update { it.copy(done = true) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                showError(e)
            } finally {
                _state.update { it.copy(submitting = false) }
            }
        }
    }

    companion object {
        const val MIN_PASSWORD = 8
        private val EMAIL_REGEX = Regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$")

        /** Converts user input to E.164. Bare 11-digit mainland numbers get +86. */
        fun normalizePhone(input: String): String? {
            val digits = input.filter { it.isDigit() }
            val result = when {
                input.trim().startsWith("+") -> "+$digits"
                digits.length == 11 && digits.startsWith("1") -> "+86$digits"
                digits.startsWith("86") && digits.length == 13 -> "+$digits"
                else -> return null
            }
            return if (result.length in 9..16) result else null
        }
    }
}
