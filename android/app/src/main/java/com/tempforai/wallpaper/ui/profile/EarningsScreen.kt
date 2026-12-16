package com.tempforai.wallpaper.ui.profile

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Card
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.tempforai.wallpaper.AppContainer
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.billing.PriceFormatter
import com.tempforai.wallpaper.data.model.Earnings
import com.tempforai.wallpaper.data.model.LedgerEntry
import com.tempforai.wallpaper.data.paging.Paginator
import com.tempforai.wallpaper.data.paging.PagingState
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.BaseViewModel
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.common.formatDate
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.ListInfiniteScrollEffect
import com.tempforai.wallpaper.ui.components.PagingFooter
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

class EarningsViewModel(container: AppContainer) : BaseViewModel() {
    private val _summary = MutableStateFlow<Earnings?>(null)
    /** Totals of the first page response; `entries` inside is ignored. */
    val summary: StateFlow<Earnings?> = _summary.asStateFlow()

    private val paginator = Paginator<LedgerEntry>(viewModelScope, { it.id }, ::showError) { cursor ->
        val earnings = container.repository.earnings(cursor)
        if (cursor == null) _summary.value = earnings
        earnings.entries
    }
    val entries: StateFlow<PagingState<LedgerEntry>> = paginator.state

    init {
        paginator.refresh()
    }

    fun refresh() = paginator.refresh(userInitiated = true)
    fun loadMore() = paginator.loadMore()
    fun retry() = paginator.retry()
}

@Composable
fun EarningsScreen(nav: AppNavigator) {
    val vm = containerViewModel(key = "earnings") { c -> EarningsViewModel(c) }
    val summary by vm.summary.collectAsStateWithLifecycle()
    val state by vm.entries.collectAsStateWithLifecycle()
    val listState = rememberLazyListState()
    CollectMessages(vm.messages)
    ListInfiniteScrollEffect(listState, state.items.size, vm::loadMore)

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.earnings_title)) },
                navigationIcon = { BackButton(nav::back) },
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
                summary?.let { s ->
                    item(key = "summary") { EarningsSummary(s) }
                }
                items(state.items, key = { it.id }) { entry ->
                    LedgerRow(entry, currency = summary?.currency ?: "CNY", onOpen = { id -> nav.detail(id) })
                }
                item(key = "footer") {
                    PagingFooter(state = state, onRetry = vm::retry, emptyText = stringResource(R.string.empty_earnings))
                }
            }
        }
    }
}

@Composable
private fun EarningsSummary(earnings: Earnings) {
    Card(
        modifier = Modifier
            .fillMaxWidth()
            .padding(16.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(20.dp),
            horizontalArrangement = Arrangement.SpaceAround,
        ) {
            SummaryCell(stringResource(R.string.earnings_pending), PriceFormatter.format(earnings.pendingCents, earnings.currency))
            SummaryCell(stringResource(R.string.earnings_paid), PriceFormatter.format(earnings.paidCents, earnings.currency))
        }
    }
    Text(
        text = stringResource(R.string.earnings_note),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp),
    )
}

@Composable
private fun SummaryCell(label: String, value: String) {
    Column {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.headlineSmall)
    }
}

@Composable
private fun LedgerRow(entry: LedgerEntry, currency: String, onOpen: (String) -> Unit) {
    val wallpaperId = entry.wallpaperId
    ListItem(
        modifier = if (wallpaperId != null) Modifier.clickable { onOpen(wallpaperId) } else Modifier,
        headlineContent = {
            Text(
                stringResource(
                    if (entry.source == "membership_pool") R.string.ledger_source_pool else R.string.ledger_source_sale,
                ),
            )
        },
        supportingContent = {
            Text(
                stringResource(
                    R.string.ledger_detail,
                    formatDate(entry.createdAt),
                    PriceFormatter.format(entry.grossCents, currency),
                    PriceFormatter.format(entry.storeFeeCents + entry.platformFeeCents, currency),
                ),
            )
        },
        trailingContent = {
            Column {
                Text("+" + PriceFormatter.format(entry.creatorCents, currency), style = MaterialTheme.typography.titleSmall)
                Text(
                    stringResource(if (entry.status == "paid") R.string.ledger_paid else R.string.ledger_pending),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
    )
}
