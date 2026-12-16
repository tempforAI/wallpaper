package com.tempforai.wallpaper.billing

import android.app.Activity
import com.tempforai.wallpaper.data.local.SessionManager
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.data.repo.WallpaperRepository
import kotlinx.coroutines.CancellationException

/** Development store: POST /v1/purchases/mock (or the in-memory demo repository). */
class MockPaymentGateway(
    private val repository: () -> WallpaperRepository,
    private val session: SessionManager,
) : PaymentGateway {

    override val isMock: Boolean = true

    override suspend fun offers(products: StoreProducts): List<StoreOffer> = products.toServerPricedOffers()

    override suspend fun purchase(
        activity: Activity,
        offer: StoreOffer,
        wallpaperId: String?,
        userId: String,
    ): PurchaseOutcome = try {
        val result = repository().mockPurchase(offer.productId, if (offer.type == OfferType.TIER) wallpaperId else null)
        session.updateMe(result.me)
        PurchaseOutcome.Success(result)
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        PurchaseOutcome.Failed(e)
    }

    override suspend fun restore(): Int = 0

    override suspend fun syncUnfinished() = Unit
}
