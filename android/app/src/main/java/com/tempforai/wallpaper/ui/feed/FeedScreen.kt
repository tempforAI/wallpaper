package com.tempforai.wallpaper.ui.feed

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.model.Category
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.repo.FeedTab
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.LocalAppContainer
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.components.DemoBadge
import com.tempforai.wallpaper.ui.components.WallpaperGrid
import com.tempforai.wallpaper.ui.components.kindLabel
import kotlinx.coroutines.flow.drop

@Composable
fun feedTabLabel(tab: FeedTab): String = when (tab) {
    FeedTab.RECOMMENDED -> stringResource(R.string.tab_recommended)
    FeedTab.LATEST -> stringResource(R.string.tab_latest)
    FeedTab.POPULAR -> stringResource(R.string.tab_popular)
    FeedTab.FOLLOWING -> stringResource(R.string.tab_following)
}

@Composable
fun FeedScreen(nav: AppNavigator) {
    val container = LocalAppContainer.current
    val vm = containerViewModel { c -> FeedViewModel({ c.repository }) }
    val paging by vm.paging.collectAsStateWithLifecycle()
    val tab by vm.tab.collectAsStateWithLifecycle()
    val filters by vm.filters.collectAsStateWithLifecycle()
    val categories by vm.categories.collectAsStateWithLifecycle()
    val isMock by container.isMock.collectAsStateWithLifecycle()
    CollectMessages(vm.messages)

    // Reload when the user signs in/out (viewer fields and the following tab change).
    LaunchedEffect(vm, container) {
        container.session.loggedIn.drop(1).collect { vm.reload() }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.app_name))
                        if (isMock) {
                            Spacer(Modifier.width(8.dp))
                            DemoBadge()
                        }
                    }
                },
                actions = {
                    IconButton(onClick = nav::search) {
                        Icon(Icons.Filled.Search, contentDescription = stringResource(R.string.cd_search))
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .fillMaxSize(),
        ) {
            TabRow(selectedTabIndex = tab.ordinal) {
                FeedTab.entries.forEach { t ->
                    Tab(selected = t == tab, onClick = { vm.selectTab(t) }, text = { Text(feedTabLabel(t)) })
                }
            }
            KindFilterRow(selected = filters.kind, onSelect = vm::setKind)
            if (categories.isNotEmpty()) {
                CategoryFilterRow(categories = categories, selected = filters.category, onSelect = vm::setCategory)
            }
            PullToRefreshBox(
                isRefreshing = paging.isRefreshing,
                onRefresh = vm::refresh,
                modifier = Modifier.fillMaxSize(),
            ) {
                WallpaperGrid(
                    state = paging,
                    onLoadMore = vm::loadMore,
                    onRetry = vm::retry,
                    onClick = { nav.detail(it.id) },
                    emptyText = stringResource(
                        if (tab == FeedTab.FOLLOWING) R.string.empty_following else R.string.empty_wallpapers,
                    ),
                )
            }
        }
    }
}

@Composable
fun KindFilterRow(selected: WallpaperKind?, onSelect: (WallpaperKind?) -> Unit) {
    LazyRow(
        contentPadding = PaddingValues(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item {
            FilterChip(selected = selected == null, onClick = { onSelect(null) }, label = { Text(stringResource(R.string.filter_all)) })
        }
        items(WallpaperKind.entries) { kind ->
            FilterChip(selected = selected == kind, onClick = { onSelect(kind) }, label = { Text(kindLabel(kind)) })
        }
    }
}

@Composable
fun CategoryFilterRow(categories: List<Category>, selected: String?, onSelect: (String?) -> Unit) {
    LazyRow(
        contentPadding = PaddingValues(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item {
            FilterChip(
                selected = selected == null,
                onClick = { onSelect(null) },
                label = { Text(stringResource(R.string.filter_all_categories)) },
            )
        }
        items(categories, key = { it.id }) { category ->
            FilterChip(
                selected = selected == category.slug,
                onClick = { onSelect(if (selected == category.slug) null else category.slug) },
                label = { Text(category.name) },
            )
        }
    }
}
