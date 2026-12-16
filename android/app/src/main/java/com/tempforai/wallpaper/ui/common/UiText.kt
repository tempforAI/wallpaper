package com.tempforai.wallpaper.ui.common

import android.content.Context
import androidx.annotation.StringRes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.platform.LocalContext
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.ErrorCodes
import com.tempforai.wallpaper.data.upload.FileTooLargeException
import com.tempforai.wallpaper.data.upload.UnsupportedMediaException
import java.io.IOException

/** Text that is resolved against resources at display time (keeps ViewModels context free). */
sealed interface UiText {
    data class Res(@StringRes val id: Int, val args: List<Any> = emptyList()) : UiText
    data class Raw(val text: String) : UiText

    fun resolve(context: Context): String = when (this) {
        is Res -> if (args.isEmpty()) context.getString(id) else context.getString(id, *args.toTypedArray())
        is Raw -> text
    }
}

@Composable
@ReadOnlyComposable
fun UiText.asString(): String = resolve(LocalContext.current)

fun uiText(@StringRes id: Int, vararg args: Any): UiText = UiText.Res(id, args.toList())

/** Maps any failure to a user-facing (Chinese by default) message. */
fun Throwable.toUiText(): UiText = when (this) {
    is UnsupportedMediaException -> UiText.Res(R.string.err_unsupported_media)
    is FileTooLargeException -> UiText.Res(R.string.err_file_too_large)
    is ApiException -> when (code) {
        ErrorCodes.NETWORK -> UiText.Res(R.string.err_network)
        ErrorCodes.UNAUTHORIZED -> UiText.Res(R.string.err_unauthorized)
        ErrorCodes.FORBIDDEN -> UiText.Res(R.string.err_forbidden)
        ErrorCodes.NOT_FOUND -> UiText.Res(R.string.err_not_found)
        ErrorCodes.CONFLICT -> UiText.Res(R.string.err_conflict)
        ErrorCodes.RATE_LIMITED -> UiText.Res(R.string.err_rate_limited)
        ErrorCodes.PAYMENT_REQUIRED -> UiText.Res(R.string.err_payment_required)
        ErrorCodes.INVALID_CODE -> UiText.Res(R.string.err_invalid_code)
        ErrorCodes.BAD_REQUEST -> if (message.isBlank()) {
            UiText.Res(R.string.err_bad_request)
        } else {
            UiText.Res(R.string.err_bad_request_detail, listOf(message))
        }
        ErrorCodes.INTERNAL -> UiText.Res(R.string.err_server)
        ErrorCodes.PRODUCT_UNAVAILABLE -> UiText.Res(R.string.err_product_unavailable)
        ErrorCodes.ALREADY_OWNED -> UiText.Res(R.string.err_already_owned)
        else -> if (code.startsWith(ErrorCodes.BILLING)) {
            UiText.Res(R.string.err_billing)
        } else {
            UiText.Res(R.string.err_unknown)
        }
    }
    is IOException -> UiText.Res(R.string.err_network)
    else -> UiText.Res(R.string.err_unknown)
}
