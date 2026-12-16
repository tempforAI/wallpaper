package com.tempforai.wallpaper.billing

import java.math.BigDecimal
import java.math.RoundingMode
import java.util.Currency
import java.util.Locale

/** Formats `amount_cents` (integer minor units) + ISO currency for display, e.g. 600 CNY → ¥6.00. */
object PriceFormatter {

    fun format(amountMinor: Long, currency: String): String {
        val code = currency.trim().uppercase(Locale.ROOT)
        val digits = runCatching { Currency.getInstance(code).defaultFractionDigits }
            .getOrDefault(2)
            .let { if (it < 0) 2 else it }
        val amount = BigDecimal.valueOf(amountMinor)
            .movePointLeft(digits)
            .setScale(digits, RoundingMode.HALF_UP)
            .toPlainString()
        val symbol = when (code) {
            "CNY", "JPY" -> "¥"
            "USD" -> "$"
            "EUR" -> "€"
            "GBP" -> "£"
            "HKD" -> "HK$"
            "TWD" -> "NT$"
            else -> null
        }
        return if (symbol != null) "$symbol$amount" else "$code $amount"
    }
}

/** ISO 8601 subscription periods used by `/v1/store/products`. */
enum class BillingPeriod {
    WEEK, MONTH, QUARTER, HALF_YEAR, YEAR, UNKNOWN;

    companion object {
        fun parse(iso: String?): BillingPeriod = when (iso?.trim()?.uppercase(Locale.ROOT)) {
            "P1W", "P7D" -> WEEK
            "P1M" -> MONTH
            "P3M" -> QUARTER
            "P6M" -> HALF_YEAR
            "P1Y", "P12M" -> YEAR
            else -> UNKNOWN
        }
    }
}
