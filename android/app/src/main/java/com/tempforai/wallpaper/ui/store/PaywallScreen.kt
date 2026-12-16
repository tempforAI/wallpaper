package com.tempforai.wallpaper.ui.store

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.WorkspacePremium
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.billing.BillingPeriod
import com.tempforai.wallpaper.billing.StoreOffer
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.asString
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.common.findActivity
import com.tempforai.wallpaper.ui.common.formatDate
import com.tempforai.wallpaper.ui.common.toUiText
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.CenteredLoading
import com.tempforai.wallpaper.ui.components.CenteredMessage

@Composable
fun PaywallScreen(nav: AppNavigator) {
    val vm = containerViewModel(key = "paywall") { c -> PaywallViewModel(c) }
    val state by vm.state.collectAsStateWithLifecycle()
    val me by vm.me.collectAsStateWithLifecycle()
    val context = LocalContext.current
    CollectMessages(vm.messages)

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.paywall_title)) },
                navigationIcon = { BackButton(nav::back) },
                actions = {
                    TextButton(
                        onClick = { if (!vm.restore()) nav.auth() },
                        enabled = !state.restoring,
                    ) { Text(stringResource(R.string.action_restore)) }
                },
            )
        },
    ) { padding ->
        val error = state.error
        when {
            state.loading -> CenteredLoading(Modifier.padding(padding))
            error != null -> CenteredMessage(
                text = error.toUiText().asString(),
                modifier = Modifier.padding(padding),
                action = { Button(onClick = vm::load) { Text(stringResource(R.string.action_retry)) } },
            )
            else -> Column(
                modifier = Modifier
                    .padding(padding)
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(
                    Icons.Filled.WorkspacePremium,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier
                        .size(56.dp)
                        .align(Alignment.CenterHorizontally),
                )
                Text(
                    stringResource(R.string.paywall_headline),
                    style = MaterialTheme.typography.headlineSmall,
                    modifier = Modifier.align(Alignment.CenterHorizontally),
                )
                Benefit(stringResource(R.string.paywall_benefit_1))
                Benefit(stringResource(R.string.paywall_benefit_2))
                Benefit(stringResource(R.string.paywall_benefit_3))

                val membership = me?.membership
                if (membership?.active == true) {
                    Card(
                        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        val expires = membership.expiresAt
                        Text(
                            text = if (expires != null) {
                                stringResource(R.string.membership_expires, formatDate(expires))
                            } else {
                                stringResource(R.string.membership_active)
                            },
                            modifier = Modifier.padding(16.dp),
                        )
                    }
                }

                if (state.offers.isEmpty()) {
                    Text(stringResource(R.string.paywall_no_products), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                state.offers.forEach { offer ->
                    OfferRow(
                        offer = offer,
                        selected = offer.productId == state.selectedId,
                        onSelect = { vm.select(offer.productId) },
                    )
                }
                if (state.isMockStore) {
                    Text(
                        stringResource(R.string.paywall_mock_notice),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.tertiary,
                    )
                }
                Button(
                    onClick = {
                        val activity = context.findActivity()
                        if (activity != null && !vm.purchase(activity)) nav.auth()
                    },
                    enabled = !state.purchasing && state.selectedId != null,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    if (state.purchasing) {
                        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    } else {
                        Text(
                            stringResource(
                                if (membership?.active == true) R.string.action_renew else R.string.action_subscribe,
                            ),
                        )
                    }
                }
                Text(
                    stringResource(R.string.paywall_terms),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun Benefit(text: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(
            Icons.Filled.CheckCircle,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(20.dp),
        )
        Text(text, modifier = Modifier.padding(start = 8.dp), style = MaterialTheme.typography.bodyLarge)
    }
}

@Composable
private fun OfferRow(offer: StoreOffer, selected: Boolean, onSelect: () -> Unit) {
    OutlinedCard(
        border = BorderStroke(
            if (selected) 2.dp else 1.dp,
            if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant,
        ),
        modifier = Modifier
            .fillMaxWidth()
            .selectable(selected = selected, onClick = onSelect, role = Role.RadioButton),
    ) {
        Row(
            modifier = Modifier.padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RadioButton(selected = selected, onClick = null)
            Column(Modifier.padding(start = 8.dp).weight(1f)) {
                Text(periodLabel(offer.period), style = MaterialTheme.typography.titleMedium)
            }
            Text(
                stringResource(R.string.price_per_period, offer.displayPrice, periodUnit(offer.period)),
                style = MaterialTheme.typography.titleMedium,
            )
        }
    }
}

@Composable
private fun periodLabel(period: BillingPeriod?): String = stringResource(
    when (period) {
        BillingPeriod.WEEK -> R.string.plan_weekly
        BillingPeriod.MONTH -> R.string.plan_monthly
        BillingPeriod.QUARTER -> R.string.plan_quarterly
        BillingPeriod.HALF_YEAR -> R.string.plan_half_year
        BillingPeriod.YEAR -> R.string.plan_yearly
        BillingPeriod.UNKNOWN, null -> R.string.plan_membership
    },
)

@Composable
private fun periodUnit(period: BillingPeriod?): String = stringResource(
    when (period) {
        BillingPeriod.WEEK -> R.string.unit_week
        BillingPeriod.MONTH -> R.string.unit_month
        BillingPeriod.QUARTER -> R.string.unit_quarter
        BillingPeriod.HALF_YEAR -> R.string.unit_half_year
        BillingPeriod.YEAR -> R.string.unit_year
        BillingPeriod.UNKNOWN, null -> R.string.unit_period
    },
)
