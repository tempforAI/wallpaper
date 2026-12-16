package com.tempforai.wallpaper.ui.common

import android.text.format.DateUtils
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val DATE_FORMAT: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd")

fun parseInstant(iso: String?): Instant? =
    iso?.let { runCatching { OffsetDateTime.parse(it).toInstant() }.getOrNull() }

/** "3 分钟前" style relative time (localised by the platform). */
fun relativeTime(iso: String?): String = parseInstant(iso)?.let {
    DateUtils.getRelativeTimeSpanString(
        it.toEpochMilli(),
        System.currentTimeMillis(),
        DateUtils.MINUTE_IN_MILLIS,
    ).toString()
}.orEmpty()

fun formatDate(iso: String?): String = parseInstant(iso)?.let {
    DATE_FORMAT.withZone(ZoneId.systemDefault()).format(it)
}.orEmpty()
