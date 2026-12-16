package com.tempforai.wallpaper.ui.profile

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.WorkspacePremium
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.billing.PriceFormatter
import com.tempforai.wallpaper.data.model.Purchase
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.LocalAppContainer
import com.tempforai.wallpaper.ui.common.LocalSnackbarHostState
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.common.formatDate
import com.tempforai.wallpaper.ui.common.toUiText
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.ListInfiniteScrollEffect
import com.tempforai.wallpaper.ui.components.PagingFooter
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
fun PurchasesScreen(nav: AppNavigator) {
    val container = LocalAppContainer.current
    val vm = containerViewModel(key = "purchases") { c ->
        PagedListViewModel<Purchase>({ it.id }) { cursor -> c.repository.myPurchases(cursor) }
    }
    val state by vm.state.collectAsStateWithLifecycle()
    val listState = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val context = LocalContext.current
    var restoring by remember { mutableStateOf(false) }
    CollectMessages(vm.messages)
    ListInfiniteScrollEffect(listState, state.items.size, vm::loadMore)

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.purchases_title)) },
                navigationIcon = { BackButton(nav::back) },
                actions = {
                    if (restoring) {
                        CircularProgressIndicator(Modifier.padding(end = 16.dp).size(20.dp), strokeWidth = 2.dp)
                    } else {
                        TextButton(
                            onClick = {
                                restoring = true
                                scope.launch {
                                    val text = try {
                                        val count = container.restorePurchases()
                                        vm.refresh()
                                        context.getString(R.string.msg_restored, count)
                                    } catch (e: CancellationException) {
                                        throw e
                                    } catch (e: Exception) {
                                        e.toUiText().resolve(context)
                                    } finally {
                                        restoring = false
                                    }
                                    snackbar.showSnackbar(text)
                                }
                            },
                        ) { Text(stringResource(R.string.action_restore)) }
                    }
                },
            )
        },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = state.isRefreshing,
            onRefresh = vm::refresh,
            modifier = Modifier
                .padding(padding)
                .fillMaxSize(),
        ) {
            LazyColumn(state = listState, modifier = Modifier.fillMaxSize()) {
                items(state.items, key = { it.id }) { purchase ->
                    PurchaseRow(purchase, onOpen = { id -> nav.detail(id) })
                }
                item(key = "footer") {
                    PagingFooter(state = state, onRetry = vm::retry, emptyText = stringResource(R.string.empty_purchases))
                }
            }
        }
    }
}

@Composable
private fun PurchaseRow(purchase: Purchase, onOpen: (String) -> Unit) {
    val wallpaperId = purchase.wallpaperId
    val isMembership = purchase.kind == "membership"
    ListItem(
        modifier = if (wallpaperId != null) Modifier.clickable { onOpen(wallpaperId) } else Modifier,
        leadingContent = {
            Icon(if (isMembership) Icons.Filled.WorkspacePremium else Icons.Filled.Image, contentDescription = null)
        },
        headlineContent = {
            Text(stringResource(if (isMembership) R.string.purchase_kind_membership else R.string.purchase_kind_wallpaper))
        },
        supportingContent = {
            val date = formatDate(purchase.purchasedAt)
            val expires = purchase.expiresAt
            Text(
                if (expires != null) {
                    stringResource(R.string.purchase_date_expires, date, formatDate(expires))
                } else {
                    date
                },
            )
        },
        trailingContent = {
            Text(
                PriceFormatter.format(purchase.amountCents, purchase.currency) +
                    if (purchase.status != "active") " · ${purchaseStatusLabel(purchase.status)}" else "",
            )
        },
    )
}

@Composable
private fun purchaseStatusLabel(status: String): String = when (status) {
    "refunded" -> stringResource(R.string.purchase_status_refunded)
    "expired" -> stringResource(R.string.purchase_status_expired)
    "pending" -> stringResource(R.string.purchase_status_pending)
    else -> status
}
