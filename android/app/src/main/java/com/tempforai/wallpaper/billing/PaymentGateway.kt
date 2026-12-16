package com.tempforai.wallpaper.billing

import android.app.Activity
import com.tempforai.wallpaper.data.model.PurchaseResult
import com.tempforai.wallpaper.data.model.StoreProducts

enum class OfferType { MEMBERSHIP, TIER }

/** A purchasable product with its store-localised price. */
data class StoreOffer(
    /** Google Play product id (or the server id in mock mode). */
    val productId: String,
    val type: OfferType,
    /** Server side id: `monthly`, `tier1`, ... */
    val serverId: String,
    val period: BillingPeriod?,
    val displayPrice: String,
)

sealed interface PurchaseOutcome {
    data class Success(val result: PurchaseResult) : PurchaseOutcome
    /** Payment pending (e.g. cash at a convenience store); access is granted once it completes. */
    data object Pending : PurchaseOutcome
    data object Cancelled : PurchaseOutcome
    data class Failed(val error: Throwable) : PurchaseOutcome
}

/** Abstraction over Google Play Billing and the development mock store. */
interface PaymentGateway {
    val isMock: Boolean

    /** Resolves store prices for the products configured on the server. */
    suspend fun offers(products: StoreProducts): List<StoreOffer>

    /**
     * Buys [offer]. For tier products [wallpaperId] is the wallpaper being unlocked.
     * The server is told about the purchase before it is consumed/acknowledged.
     */
    suspend fun purchase(activity: Activity, offer: StoreOffer, wallpaperId: String?, userId: String): PurchaseOutcome

    /** Re-syncs every owned purchase with the server ("恢复购买"). Returns how many were synced. */
    suspend fun restore(): Int

    /** Finishes purchases that were paid but never verified/consumed (called on start). */
    suspend fun syncUnfinished()
}

/** Offers priced from the server's amount_cents (used by the mock store and as a fallback). */
fun StoreProducts.toServerPricedOffers(): List<StoreOffer> =
    memberships.map {
        StoreOffer(
            productId = it.googleProductId ?: it.id,
            type = OfferType.MEMBERSHIP,
            serverId = it.id,
            period = BillingPeriod.parse(it.period),
            displayPrice = PriceFormatter.format(it.amountCents, it.currency),
        )
    } + tiers.map {
        StoreOffer(
            productId = it.googleProductId ?: it.id,
            type = OfferType.TIER,
            serverId = it.id,
            period = null,
            displayPrice = PriceFormatter.format(it.amountCents, it.currency),
        )
    }
