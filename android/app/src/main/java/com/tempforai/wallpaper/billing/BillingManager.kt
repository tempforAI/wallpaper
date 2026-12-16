package com.tempforai.wallpaper.billing

import android.app.Activity
import android.content.Context
import android.util.Log
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.ConsumeParams
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.PurchasesUpdatedListener
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import com.android.billingclient.api.acknowledgePurchase
import com.android.billingclient.api.consumePurchase
import com.android.billingclient.api.queryProductDetails
import com.android.billingclient.api.queryPurchasesAsync
import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.ErrorCodes
import com.tempforai.wallpaper.data.local.SessionManager
import com.tempforai.wallpaper.data.model.GooglePurchaseRequest
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.data.repo.WallpaperRepository
import java.util.concurrent.ConcurrentHashMap
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Google Play Billing (Library 7) implementation of [PaymentGateway].
 *
 * Flow: launch purchase with obfuscatedAccountId = user id (and obfuscatedProfileId =
 * wallpaper id for tier purchases, so restores know what a consumable unlocked) →
 * POST /v1/purchases/google → only then consume (tiers) / acknowledge (subscriptions).
 */
class BillingManager(
    context: Context,
    private val repository: () -> WallpaperRepository,
    private val session: SessionManager,
    private val scope: CoroutineScope,
) : PaymentGateway, PurchasesUpdatedListener {

    override val isMock: Boolean = false

    private val client: BillingClient = BillingClient.newBuilder(context.applicationContext)
        .setListener(this)
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .build()

    private val connectLock = Mutex()
    private val verifyLock = Mutex()
    private val details = ConcurrentHashMap<String, ProductDetails>()

    @Volatile
    private var activeFlow: CompletableDeferred<PurchaseUpdate>? = null

    private class PurchaseUpdate(val result: BillingResult, val purchases: List<Purchase>)

    // ---- Connection ----

    private suspend fun ensureConnected() {
        connectLock.withLock {
            if (client.isReady) return
            val result = suspendCancellableCoroutine<BillingResult> { cont ->
                client.startConnection(object : BillingClientStateListener {
                    override fun onBillingSetupFinished(billingResult: BillingResult) {
                        if (cont.isActive) cont.resume(billingResult)
                    }

                    override fun onBillingServiceDisconnected() {
                        // Reconnected lazily on the next call.
                    }
                })
            }
            if (result.responseCode != BillingClient.BillingResponseCode.OK) throw billingError(result)
        }
    }

    private fun billingError(result: BillingResult): ApiException =
        ApiException(0, "${ErrorCodes.BILLING}_${result.responseCode}", result.debugMessage)

    // ---- Products ----

    private suspend fun queryDetails(ids: List<String>, type: String): List<ProductDetails> {
        if (ids.isEmpty()) return emptyList()
        val params = QueryProductDetailsParams.newBuilder()
            .setProductList(
                ids.distinct().map { id ->
                    QueryProductDetailsParams.Product.newBuilder()
                        .setProductId(id)
                        .setProductType(type)
                        .build()
                },
            )
            .build()
        val result = client.queryProductDetails(params)
        if (result.billingResult.responseCode != BillingClient.BillingResponseCode.OK) {
            throw billingError(result.billingResult)
        }
        val list = result.productDetailsList.orEmpty()
        list.forEach { details[it.productId] = it }
        return list
    }

    override suspend fun offers(products: StoreProducts): List<StoreOffer> {
        ensureConnected()
        val subs = queryDetails(products.memberships.mapNotNull { it.googleProductId }, BillingClient.ProductType.SUBS)
            .associateBy { it.productId }
        val inApp = queryDetails(products.tiers.mapNotNull { it.googleProductId }, BillingClient.ProductType.INAPP)
            .associateBy { it.productId }

        val memberships = products.memberships.mapNotNull { m ->
            val id = m.googleProductId ?: return@mapNotNull null
            val d = subs[id] ?: return@mapNotNull null
            val price = d.subscriptionOfferDetails
                ?.firstOrNull()
                ?.pricingPhases
                ?.pricingPhaseList
                ?.lastOrNull()
                ?.formattedPrice
                ?: PriceFormatter.format(m.amountCents, m.currency)
            StoreOffer(id, OfferType.MEMBERSHIP, m.id, BillingPeriod.parse(m.period), price)
        }
        val tiers = products.tiers.mapNotNull { t ->
            val id = t.googleProductId ?: return@mapNotNull null
            val d = inApp[id] ?: return@mapNotNull null
            val price = d.oneTimePurchaseOfferDetails?.formattedPrice ?: PriceFormatter.format(t.amountCents, t.currency)
            StoreOffer(id, OfferType.TIER, t.id, null, price)
        }
        return memberships + tiers
    }

    // ---- Purchase ----

    override suspend fun purchase(
        activity: Activity,
        offer: StoreOffer,
        wallpaperId: String?,
        userId: String,
    ): PurchaseOutcome {
        return try {
            ensureConnected()
            val isSub = offer.type == OfferType.MEMBERSHIP
            val type = if (isSub) BillingClient.ProductType.SUBS else BillingClient.ProductType.INAPP
            val productDetails = details[offer.productId]
                ?: queryDetails(listOf(offer.productId), type).firstOrNull()
                ?: return PurchaseOutcome.Failed(ApiException(0, ErrorCodes.PRODUCT_UNAVAILABLE, offer.productId))

            val productParams = BillingFlowParams.ProductDetailsParams.newBuilder()
                .setProductDetails(productDetails)
            if (isSub) {
                val offerToken = productDetails.subscriptionOfferDetails?.firstOrNull()?.offerToken
                    ?: return PurchaseOutcome.Failed(ApiException(0, ErrorCodes.PRODUCT_UNAVAILABLE, offer.productId))
                productParams.setOfferToken(offerToken)
            }
            val flowBuilder = BillingFlowParams.newBuilder()
                .setProductDetailsParamsList(listOf(productParams.build()))
                .setObfuscatedAccountId(userId)
            if (!isSub && wallpaperId != null) flowBuilder.setObfuscatedProfileId(wallpaperId)

            val deferred = CompletableDeferred<PurchaseUpdate>()
            activeFlow = deferred
            val launch = withContext(Dispatchers.Main) { client.launchBillingFlow(activity, flowBuilder.build()) }
            if (launch.responseCode != BillingClient.BillingResponseCode.OK) {
                activeFlow = null
                return if (launch.responseCode == BillingClient.BillingResponseCode.USER_CANCELED) {
                    PurchaseOutcome.Cancelled
                } else {
                    PurchaseOutcome.Failed(billingError(launch))
                }
            }
            val update = deferred.await()
            when (update.result.responseCode) {
                BillingClient.BillingResponseCode.OK -> {
                    val purchase = update.purchases.firstOrNull { offer.productId in it.products }
                        ?: update.purchases.firstOrNull()
                        ?: return PurchaseOutcome.Failed(billingError(update.result))
                    handlePurchase(purchase, isSub)
                }
                BillingClient.BillingResponseCode.USER_CANCELED -> PurchaseOutcome.Cancelled
                BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> {
                    // A previous tier purchase was paid but never consumed: finish it now.
                    syncUnfinished()
                    PurchaseOutcome.Failed(ApiException(0, ErrorCodes.ALREADY_OWNED, offer.productId))
                }
                else -> PurchaseOutcome.Failed(billingError(update.result))
            }
        } catch (e: CancellationException) {
            activeFlow = null
            throw e
        } catch (e: Exception) {
            activeFlow = null
            PurchaseOutcome.Failed(e)
        }
    }

    override fun onPurchasesUpdated(result: BillingResult, purchases: MutableList<Purchase>?) {
        val flow = activeFlow
        if (flow != null) {
            activeFlow = null
            flow.complete(PurchaseUpdate(result, purchases.orEmpty().toList()))
            return
        }
        // Update without an active flow, e.g. a pending purchase that completed later.
        if (result.responseCode == BillingClient.BillingResponseCode.OK && !purchases.isNullOrEmpty()) {
            val copy = purchases.toList()
            scope.launch {
                copy.forEach { p -> runCatching { handlePurchase(p, isSubscription(p)) } }
            }
        }
    }

    private fun isSubscription(purchase: Purchase): Boolean = purchase.products.any { id ->
        details[id]?.productType == BillingClient.ProductType.SUBS || id.startsWith("member_")
    }

    /** Verifies with the backend, then consumes/acknowledges. */
    private suspend fun handlePurchase(purchase: Purchase, isSub: Boolean): PurchaseOutcome =
        verifyLock.withLock {
            when (purchase.purchaseState) {
                Purchase.PurchaseState.PENDING -> PurchaseOutcome.Pending
                Purchase.PurchaseState.PURCHASED -> {
                    val productId = purchase.products.firstOrNull()
                        ?: return@withLock PurchaseOutcome.Failed(ApiException(0, ErrorCodes.UNKNOWN, "no product"))
                    val wallpaperId = if (isSub) null else purchase.accountIdentifiers?.obfuscatedProfileId
                    val result = repository().verifyGooglePurchase(
                        GooglePurchaseRequest(
                            productId = productId,
                            purchaseToken = purchase.purchaseToken,
                            wallpaperId = wallpaperId,
                            subscription = isSub,
                        ),
                    )
                    if (isSub) {
                        if (!purchase.isAcknowledged) {
                            val ack = client.acknowledgePurchase(
                                AcknowledgePurchaseParams.newBuilder().setPurchaseToken(purchase.purchaseToken).build(),
                            )
                            if (ack.responseCode != BillingClient.BillingResponseCode.OK) {
                                Log.w(TAG, "acknowledge failed: ${ack.responseCode} ${ack.debugMessage}")
                            }
                        }
                    } else {
                        val consume = client.consumePurchase(
                            ConsumeParams.newBuilder().setPurchaseToken(purchase.purchaseToken).build(),
                        )
                        if (consume.billingResult.responseCode != BillingClient.BillingResponseCode.OK) {
                            Log.w(TAG, "consume failed: ${consume.billingResult.responseCode}")
                        }
                    }
                    session.updateMe(result.me)
                    PurchaseOutcome.Success(result)
                }
                else -> PurchaseOutcome.Failed(ApiException(0, ErrorCodes.UNKNOWN, "unspecified purchase state"))
            }
        }

    // ---- Restore ----

    private suspend fun ownedPurchases(type: String): List<Purchase> {
        val result = client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(type).build())
        if (result.billingResult.responseCode != BillingClient.BillingResponseCode.OK) {
            throw billingError(result.billingResult)
        }
        return result.purchasesList.filter { it.purchaseState == Purchase.PurchaseState.PURCHASED }
    }

    override suspend fun restore(): Int {
        if (!session.isLoggedIn) return 0
        ensureConnected()
        var synced = 0
        for (p in ownedPurchases(BillingClient.ProductType.INAPP)) {
            if (handlePurchase(p, isSub = false) is PurchaseOutcome.Success) synced++
        }
        for (p in ownedPurchases(BillingClient.ProductType.SUBS)) {
            if (handlePurchase(p, isSub = true) is PurchaseOutcome.Success) synced++
        }
        return synced
    }

    override suspend fun syncUnfinished() {
        if (!session.isLoggedIn) return
        try {
            ensureConnected()
            // Unconsumed one-time purchases are always unfinished (tiers are consumables).
            ownedPurchases(BillingClient.ProductType.INAPP).forEach { handlePurchase(it, isSub = false) }
            ownedPurchases(BillingClient.ProductType.SUBS)
                .filter { !it.isAcknowledged }
                .forEach { handlePurchase(it, isSub = true) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "syncUnfinished failed", e)
        }
    }

    private companion object {
        const val TAG = "BillingManager"
    }
}
