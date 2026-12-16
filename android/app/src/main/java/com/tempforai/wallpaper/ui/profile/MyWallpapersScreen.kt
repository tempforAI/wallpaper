package com.tempforai.wallpaper.ui.profile

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.WallpaperGrid

enum class MyListType { UPLOADS, FAVORITES, LIKES, DOWNLOADS }

@Composable
fun myListTitle(type: MyListType): String = stringResource(
    when (type) {
        MyListType.UPLOADS -> R.string.me_uploads
        MyListType.FAVORITES -> R.string.me_favorites
        MyListType.LIKES -> R.string.me_likes
        MyListType.DOWNLOADS -> R.string.me_downloads
    },
)

@Composable
fun MyWallpapersScreen(nav: AppNavigator, type: MyListType) {
    val vm = containerViewModel(key = "mine-${type.name}") { c ->
        PagedListViewModel<Wallpaper>({ it.id }) { cursor ->
            val repo = c.repository
            when (type) {
                MyListType.UPLOADS -> repo.myWallpapers(null, cursor)
                MyListType.FAVORITES -> repo.myFavorites(cursor)
                MyListType.LIKES -> repo.myLikes(cursor)
                MyListType.DOWNLOADS -> repo.myDownloads(cursor)
            }
        }
    }
    val state by vm.state.collectAsStateWithLifecycle()
    CollectMessages(vm.messages)

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(myListTitle(type)) },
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
            WallpaperGrid(
                state = state,
                onLoadMore = vm::loadMore,
                onRetry = vm::retry,
                onClick = { nav.detail(it.id) },
                emptyText = stringResource(R.string.empty_list),
                showStatus = type == MyListType.UPLOADS,
            )
        }
    }
}
