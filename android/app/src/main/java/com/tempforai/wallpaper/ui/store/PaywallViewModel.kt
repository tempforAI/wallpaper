package com.tempforai.wallpaper.ui.store

import android.app.Activity
import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.AppContainer
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.billing.OfferType
import com.tempforai.wallpaper.billing.PurchaseOutcome
import com.tempforai.wallpaper.billing.StoreOffer
import com.tempforai.wallpaper.data.model.StoreProducts
import com.tempforai.wallpaper.ui.common.BaseViewModel
import com.tempforai.wallpaper.ui.common.UiText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class PaywallState(
    val loading: Boolean = true,
    val error: Throwable? = null,
    val products: StoreProducts? = null,
    val offers: List<StoreOffer> = emptyList(),
    val selectedId: String? = null,
    val isMockStore: Boolean = false,
    val purchasing: Boolean = false,
    val restoring: Boolean = false,
)

class PaywallViewModel(private val container: AppContainer) : BaseViewModel() {

    private val _state = MutableStateFlow(PaywallState())
    val state: StateFlow<PaywallState> = _state.asStateFlow()

    val me = container.session.me
    val loggedIn = container.session.loggedIn

    init {
        load()
    }

    fun load() {
        _state.update { it.copy(loading = true, error = null) }
        viewModelScope.launch {
            try {
                val products = container.repository.storeProducts()
                val gateway = container.paymentGateway(products)
                val offers = gateway.offers(products).filter { it.type == OfferType.MEMBERSHIP }
                _state.update {
                    it.copy(
                        loading = false,
                        products = products,
                        offers = offers,
                        isMockStore = gateway.isMock,
                        // Default to the longest period (usually the best value).
                        selectedId = it.selectedId ?: offers.maxByOrNull { o -> o.period?.ordinal ?: -1 }?.productId,
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(loading = false, error = e) }
            }
        }
    }

    fun select(productId: String) = _state.update { it.copy(selectedId = productId) }

    /** Returns false when the user has to sign in first. */
    fun purchase(activity: Activity): Boolean {
        if (!container.session.isLoggedIn) return false
        val s = _state.value
        val products = s.products ?: return true
        val offer = s.offers.firstOrNull { it.productId == s.selectedId } ?: return true
        if (s.purchasing) return true
        _state.update { it.copy(purchasing = true) }
        viewModelScope.launch {
            try {
                val userId = container.session.userId
                    ?: container.repository.me().also { container.session.updateMe(it) }.id
                when (val outcome = container.paymentGateway(products).purchase(activity, offer, null, userId)) {
                    is PurchaseOutcome.Success -> {
                        container.session.updateMe(outcome.result.me)
                        showMessage(UiText.Res(R.string.msg_membership_success))
                    }
                    PurchaseOutcome.Pending -> showMessage(UiText.Res(R.string.msg_purchase_pending))
                    PurchaseOutcome.Cancelled -> Unit
                    is PurchaseOutcome.Failed -> showError(outcome.error)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                showError(e)
            } finally {
                _state.update { it.copy(purchasing = false) }
            }
        }
        return true
    }

    /** Returns false when the user has to sign in first. */
    fun restore(): Boolean {
        if (!container.session.isLoggedIn) return false
        if (_state.value.restoring) return true
        _state.update { it.copy(restoring = true) }
        viewModelScope.launch {
            try {
                val count = container.restorePurchases()
                container.refreshMe()
                showMessage(UiText.Res(R.string.msg_restored, listOf(count)))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                showError(e)
            } finally {
                _state.update { it.copy(restoring = false) }
            }
        }
        return true
    }
}
