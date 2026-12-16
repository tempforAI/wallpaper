package com.tempforai.wallpaper.ui.profile

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.asString
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.common.toUiText
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.CenteredMessage
import com.tempforai.wallpaper.ui.components.ReportDialog
import com.tempforai.wallpaper.ui.components.WallpaperGrid

@Composable
fun UserProfileScreen(nav: AppNavigator, userId: String) {
    val vm = containerViewModel(key = "user-$userId") { c -> UserProfileViewModel(c, userId) }
    val profile by vm.profile.collectAsStateWithLifecycle()
    val error by vm.error.collectAsStateWithLifecycle()
    var menuOpen by remember { mutableStateOf(false) }
    var reporting by remember { mutableStateOf(false) }
    CollectMessages(vm.messages)

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(profile?.displayName.orEmpty()) },
                navigationIcon = { BackButton(nav::back) },
                actions = {
                    if (profile?.viewer?.isSelf == false) {
                        Box {
                            IconButton(onClick = { menuOpen = true }) {
                                Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.cd_more))
                            }
                            DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                                DropdownMenuItem(
                                    text = { Text(stringResource(R.string.action_report_user)) },
                                    onClick = {
                                        menuOpen = false
                                        reporting = true
                                    },
                                )
                            }
                        }
                    }
                },
            )
        },
    ) { padding ->
        val currentError = error
        if (profile == null && currentError != null) {
            CenteredMessage(
                text = currentError.toUiText().asString(),
                modifier = Modifier.padding(padding),
                action = { Button(onClick = { vm.load() }) { Text(stringResource(R.string.action_retry)) } },
            )
        } else {
            ProfileBody(nav, vm, padding)
        }
    }

    if (reporting) {
        ReportDialog(
            onDismiss = { reporting = false },
            onSubmit = { reason ->
                reporting = false
                if (!vm.report(reason)) nav.auth()
            },
        )
    }
}

@Composable
private fun ProfileBody(nav: AppNavigator, vm: UserProfileViewModel, padding: PaddingValues) {
    val profile by vm.profile.collectAsStateWithLifecycle()
    val wallpapers by vm.wallpapers.collectAsStateWithLifecycle()
        PullToRefreshBox(
            isRefreshing = wallpapers.isRefreshing,
            onRefresh = vm::refresh,
            modifier = Modifier
                .padding(padding)
                .fillMaxSize(),
        ) {
            WallpaperGrid(
                state = wallpapers,
                onLoadMore = vm::loadMore,
                onRetry = vm::retry,
                onClick = { nav.detail(it.id) },
                emptyText = stringResource(R.string.empty_user_wallpapers),
                header = {
                    profile?.let { p ->
                        ProfileHeader(
                            name = p.displayName,
                            avatarUrl = p.avatarUrl,
                            bio = p.bio,
                            stats = p.stats,
                            onFollowers = { nav.userList(p.id, UserListType.FOLLOWERS) },
                            onFollowing = { nav.userList(p.id, UserListType.FOLLOWING) },
                            modifier = Modifier.padding(bottom = 8.dp),
                            trailing = {
                                if (!p.viewer.isSelf) {
                                    val onFollow = { if (!vm.toggleFollow()) nav.auth() }
                                    if (p.viewer.following) {
                                        OutlinedButton(onClick = onFollow) { Text(stringResource(R.string.action_unfollow)) }
                                    } else {
                                        Button(onClick = onFollow) { Text(stringResource(R.string.action_follow)) }
                                    }
                                }
                            },
                        )
                    }
                },
            )
        }
}
