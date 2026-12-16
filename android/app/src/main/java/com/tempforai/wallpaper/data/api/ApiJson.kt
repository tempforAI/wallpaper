package com.tempforai.wallpaper.data.api

import kotlinx.serialization.json.Json

/** Shared Json configuration for the API: snake_case keys are mapped with @SerialName. */
val ApiJson: Json = Json {
    ignoreUnknownKeys = true
    coerceInputValues = true
    explicitNulls = false
    encodeDefaults = true
    isLenient = false
}
