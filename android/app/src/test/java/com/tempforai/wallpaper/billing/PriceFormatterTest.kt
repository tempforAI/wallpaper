package com.tempforai.wallpaper.billing

import com.tempforai.wallpaper.data.model.MembershipProduct
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.data.model.TierProduct
import org.junit.Assert.assertEquals
import org.junit.Test

class PriceFormatterTest {

    @Test
    fun formatsMinorUnits() {
        assertEquals("¥6.00", PriceFormatter.format(600, "CNY"))
        assertEquals("¥12.50", PriceFormatter.format(1250, "cny"))
        assertEquals("$0.99", PriceFormatter.format(99, "USD"))
        assertEquals("¥500", PriceFormatter.format(500, "JPY"))
        assertEquals("XYZ 12.34", PriceFormatter.format(1234, "XYZ"))
    }

    @Test
    fun parsesBillingPeriods() {
        assertEquals(BillingPeriod.MONTH, BillingPeriod.parse("P1M"))
        assertEquals(BillingPeriod.YEAR, BillingPeriod.parse("p1y"))
        assertEquals(BillingPeriod.WEEK, BillingPeriod.parse("P7D"))
        assertEquals(BillingPeriod.UNKNOWN, BillingPeriod.parse(null))
    }

    @Test
    fun serverPricedOffersUseGoogleIds() {
        val offers = StoreProducts(
            memberships = listOf(MembershipProduct(id = "monthly", period = "P1M", googleProductId = "member_monthly", amountCents = 1200)),
            tiers = listOf(TierProduct(id = "tier1", googleProductId = "wallpaper_tier1", amountCents = 600)),
        ).toServerPricedOffers()

        assertEquals(listOf("member_monthly", "wallpaper_tier1"), offers.map { it.productId })
        assertEquals(OfferType.MEMBERSHIP, offers[0].type)
        assertEquals(BillingPeriod.MONTH, offers[0].period)
        assertEquals("¥12.00", offers[0].displayPrice)
        assertEquals("tier1", offers[1].serverId)
    }
}
