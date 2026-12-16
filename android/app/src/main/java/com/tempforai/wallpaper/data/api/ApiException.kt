package com.tempforai.wallpaper.data.api

import com.tempforai.wallpaper.data.model.ApiErrorEnvelope
import java.io.IOException
import kotlinx.coroutines.CancellationException
import retrofit2.HttpException
import retrofit2.Response

/**
 * Error returned by the backend: `{"error": {"code": "...", "message": "..."}}`.
 * [httpStatus] is 0 for client-side failures that never reached the server.
 */
class ApiException(
    val httpStatus: Int,
    val code: String,
    override val message: String,
) : Exception(message) {
    val isUnauthorized: Boolean get() = httpStatus == 401 || code == ErrorCodes.UNAUTHORIZED
    val isPaymentRequired: Boolean get() = httpStatus == 402 || code == ErrorCodes.PAYMENT_REQUIRED

    companion object {
        fun fromBody(httpStatus: Int, body: String?): ApiException {
            val parsed = body
                ?.takeIf { it.isNotBlank() }
                ?.let { runCatching { ApiJson.decodeFromString(ApiErrorEnvelope.serializer(), it) }.getOrNull() }
            val code = parsed?.error?.code?.takeIf { it.isNotBlank() } ?: defaultCodeFor(httpStatus)
            val message = parsed?.error?.message.orEmpty()
            return ApiException(httpStatus, code, message)
        }

        fun defaultCodeFor(status: Int): String = when (status) {
            400 -> ErrorCodes.BAD_REQUEST
            401 -> ErrorCodes.UNAUTHORIZED
            402 -> ErrorCodes.PAYMENT_REQUIRED
            403 -> ErrorCodes.FORBIDDEN
            404 -> ErrorCodes.NOT_FOUND
            409 -> ErrorCodes.CONFLICT
            429 -> ErrorCodes.RATE_LIMITED
            else -> ErrorCodes.INTERNAL
        }
    }
}

object ErrorCodes {
    const val BAD_REQUEST = "bad_request"
    const val UNAUTHORIZED = "unauthorized"
    const val FORBIDDEN = "forbidden"
    const val NOT_FOUND = "not_found"
    const val CONFLICT = "conflict"
    const val RATE_LIMITED = "rate_limited"
    const val PAYMENT_REQUIRED = "payment_required"
    const val INVALID_CODE = "invalid_code"
    const val INTERNAL = "internal"

    // Client-side codes (never sent by the server).
    const val NETWORK = "network"
    const val UNKNOWN = "unknown"
    const val BILLING = "billing"
    const val PRODUCT_UNAVAILABLE = "product_unavailable"
    const val ALREADY_OWNED = "already_owned"
}

/** Runs a Retrofit call and converts transport/HTTP failures into [ApiException]. */
suspend fun <T> apiCall(block: suspend () -> T): T {
    try {
        return block()
    } catch (e: CancellationException) {
        throw e
    } catch (e: ApiException) {
        throw e
    } catch (e: HttpException) {
        val body = runCatching { e.response()?.errorBody()?.string() }.getOrNull()
        throw ApiException.fromBody(e.code(), body)
    } catch (e: IOException) {
        throw ApiException(0, ErrorCodes.NETWORK, e.message.orEmpty())
    } catch (e: kotlinx.serialization.SerializationException) {
        throw ApiException(0, ErrorCodes.UNKNOWN, e.message.orEmpty())
    }
}

/** For endpoints answering 204/201 without a body we use Response<Unit>. */
fun Response<Unit>.requireSuccess() {
    if (!isSuccessful) {
        val body = runCatching { errorBody()?.string() }.getOrNull()
        throw ApiException.fromBody(code(), body)
    }
}
