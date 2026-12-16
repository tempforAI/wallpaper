package com.tempforai.wallpaper.ui.category

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.repo.FeedTab
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.WallpaperGrid
import com.tempforai.wallpaper.ui.feed.FeedFilters
import com.tempforai.wallpaper.ui.feed.FeedViewModel
import com.tempforai.wallpaper.ui.feed.KindFilterRow
import com.tempforai.wallpaper.ui.feed.feedTabLabel

private val browseTabs = listOf(FeedTab.LATEST, FeedTab.POPULAR, FeedTab.RECOMMENDED)

/** Wallpapers of one category or tag. */
@Composable
fun BrowseScreen(nav: AppNavigator, category: String?, tag: String?, title: String) {
    val vm = containerViewModel(key = "browse-$category-$tag") { c ->
        FeedViewModel(
            repository = { c.repository },
            initialFilters = FeedFilters(category = category, tag = tag),
            initialTab = FeedTab.LATEST,
            loadCategories = false,
        )
    }
    val paging by vm.paging.collectAsStateWithLifecycle()
    val tab by vm.tab.collectAsStateWithLifecycle()
    val filters by vm.filters.collectAsStateWithLifecycle()
    CollectMessages(vm.messages)

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(title) },
                navigationIcon = { BackButton(nav::back) },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .fillMaxSize(),
        ) {
            TabRow(selectedTabIndex = browseTabs.indexOf(tab).coerceAtLeast(0)) {
                browseTabs.forEach { t ->
                    Tab(selected = t == tab, onClick = { vm.selectTab(t) }, text = { Text(feedTabLabel(t)) })
                }
            }
            KindFilterRow(selected = filters.kind, onSelect = vm::setKind)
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
                    emptyText = stringResource(R.string.empty_wallpapers),
                )
            }
        }
    }
}
