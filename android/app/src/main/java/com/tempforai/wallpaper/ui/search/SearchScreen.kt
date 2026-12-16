package com.tempforai.wallpaper.ui.search

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.PagingFooter
import com.tempforai.wallpaper.ui.components.UserRow
import com.tempforai.wallpaper.ui.components.WallpaperGrid
import com.tempforai.wallpaper.ui.feed.KindFilterRow

@Composable
fun SearchScreen(nav: AppNavigator) {
    val vm = containerViewModel { c -> SearchViewModel({ c.repository }, { c.session.isLoggedIn }) }
    val query by vm.query.collectAsStateWithLifecycle()
    val submitted by vm.submitted.collectAsStateWithLifecycle()
    val tab by vm.tab.collectAsStateWithLifecycle()
    val kind by vm.kind.collectAsStateWithLifecycle()
    val tags by vm.tags.collectAsStateWithLifecycle()
    val wallpapers by vm.wallpapers.collectAsStateWithLifecycle()
    val users by vm.users.collectAsStateWithLifecycle()
    val keyboard = LocalSoftwareKeyboardController.current
    val focusRequester = remember { FocusRequester() }
    CollectMessages(vm.messages)

    LaunchedEffect(Unit) { focusRequester.requestFocus() }

    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = { BackButton(nav::back) },
                title = {
                    TextField(
                        value = query,
                        onValueChange = vm::onQueryChange,
                        placeholder = { Text(stringResource(R.string.search_hint)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions = KeyboardActions(
                            onSearch = {
                                vm.submit()
                                keyboard?.hide()
                            },
                        ),
                        trailingIcon = {
                            if (query.isNotEmpty()) {
                                IconButton(onClick = { vm.onQueryChange("") }) {
                                    Icon(Icons.Filled.Clear, contentDescription = stringResource(R.string.cd_clear))
                                }
                            }
                        },
                        colors = TextFieldDefaults.colors(
                            focusedContainerColor = Color.Transparent,
                            unfocusedContainerColor = Color.Transparent,
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .focusRequester(focusRequester),
                    )
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .fillMaxSize(),
        ) {
            if (submitted.isEmpty()) {
                Column(Modifier.padding(16.dp)) {
                    Text(stringResource(R.string.popular_tags), style = MaterialTheme.typography.titleMedium)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        tags.forEach { tag ->
                            AssistChip(onClick = { nav.browseTag(tag.name) }, label = { Text("#${tag.name}") })
                        }
                    }
                }
            } else {
                TabRow(selectedTabIndex = tab.ordinal) {
                    Tab(
                        selected = tab == SearchTab.WALLPAPERS,
                        onClick = { vm.selectTab(SearchTab.WALLPAPERS) },
                        text = { Text(stringResource(R.string.search_tab_wallpapers)) },
                    )
                    Tab(
                        selected = tab == SearchTab.USERS,
                        onClick = { vm.selectTab(SearchTab.USERS) },
                        text = { Text(stringResource(R.string.search_tab_users)) },
                    )
                }
                when (tab) {
                    SearchTab.WALLPAPERS -> {
                        KindFilterRow(selected = kind, onSelect = vm::setKind)
                        WallpaperGrid(
                            state = wallpapers,
                            onLoadMore = vm::loadMoreWallpapers,
                            onRetry = vm::retryWallpapers,
                            onClick = { nav.detail(it.id) },
                            emptyText = stringResource(R.string.empty_search),
                        )
                    }
                    SearchTab.USERS -> {
                        val listState = rememberLazyListState()
                        val nearEnd by remember(listState) {
                            derivedStateOf {
                                val info = listState.layoutInfo
                                val last = info.visibleItemsInfo.lastOrNull()?.index ?: -1
                                info.totalItemsCount > 0 && last >= info.totalItemsCount - 4
                            }
                        }
                        LaunchedEffect(nearEnd, users.items.size) { if (nearEnd) vm.loadMoreUsers() }
                        LazyColumn(state = listState, modifier = Modifier.fillMaxSize()) {
                            items(users.items, key = { it.id }) { user ->
                                UserRow(
                                    user = user,
                                    onClick = { nav.user(user.id) },
                                    onToggleFollow = { vm.toggleFollow(user) { nav.auth() } },
                                )
                            }
                            item(key = "footer") {
                                PagingFooter(state = users, onRetry = vm::retryUsers, emptyText = stringResource(R.string.empty_search))
                            }
                        }
                    }
                }
            }
        }
    }
}
