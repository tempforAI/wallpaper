package com.tempforai.wallpaper.ui.profile

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.model.UserProfile
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.PagingFooter
import com.tempforai.wallpaper.ui.components.UserRow

enum class UserListType { FOLLOWERS, FOLLOWING }

@Composable
fun UserListScreen(nav: AppNavigator, userId: String, type: UserListType) {
    val vm = containerViewModel(key = "users-$userId-${type.name}") { c ->
        PagedListViewModel<UserProfile>({ it.id }) { cursor ->
            when (type) {
                UserListType.FOLLOWERS -> c.repository.followers(userId, cursor)
                UserListType.FOLLOWING -> c.repository.following(userId, cursor)
            }
        }
    }
    val state by vm.state.collectAsStateWithLifecycle()
    val listState = rememberLazyListState()
    CollectMessages(vm.messages)

    val nearEnd by remember(listState) {
        derivedStateOf {
            val info = listState.layoutInfo
            val last = info.visibleItemsInfo.lastOrNull()?.index ?: -1
            info.totalItemsCount > 0 && last >= info.totalItemsCount - 4
        }
    }
    LaunchedEffect(nearEnd, state.items.size) { if (nearEnd) vm.loadMore() }

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Text(stringResource(if (type == UserListType.FOLLOWERS) R.string.followers else R.string.following))
                },
                navigationIcon = { BackButton(nav::back) },
            )
        },
    ) { padding ->
        LazyColumn(
            state = listState,
            modifier = Modifier
                .padding(padding)
                .fillMaxSize(),
        ) {
            items(state.items, key = { it.id }) { user ->
                UserRow(user = user, onClick = { nav.user(user.id) }, onToggleFollow = null)
            }
            item(key = "footer") {
                PagingFooter(state = state, onRetry = vm::retry, emptyText = stringResource(R.string.empty_list))
            }
        }
    }
}
