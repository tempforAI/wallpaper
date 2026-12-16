package com.tempforai.wallpaper.ui.profile

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.AccountBalanceWallet
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.ShoppingBag
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.ThumbUp
import androidx.compose.material.icons.filled.Upload
import androidx.compose.material.icons.filled.WorkspacePremium
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.model.Me
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.common.formatDate
import com.tempforai.wallpaper.ui.components.DemoBadge

@Composable
fun MeScreen(nav: AppNavigator) {
    val vm = containerViewModel { c -> MeViewModel(c) }
    val me by vm.me.collectAsStateWithLifecycle()
    val loggedIn by vm.loggedIn.collectAsStateWithLifecycle()
    val stats by vm.stats.collectAsStateWithLifecycle()
    val isMock by vm.isMock.collectAsStateWithLifecycle()

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { vm.refresh() }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.nav_me)) },
                actions = {
                    if (isMock) DemoBadge(Modifier.padding(end = 4.dp))
                    IconButton(onClick = nav::settings) {
                        Icon(Icons.Filled.Settings, contentDescription = stringResource(R.string.settings_title))
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
        ) {
            val current = me
            if (!loggedIn) {
                LoggedOutCard(onLogin = nav::auth)
            } else if (current == null) {
                Text(
                    text = stringResource(R.string.loading),
                    modifier = Modifier.padding(16.dp),
                    style = MaterialTheme.typography.bodyMedium,
                )
            } else {
                ProfileHeader(
                    name = current.displayName,
                    avatarUrl = current.avatarUrl,
                    bio = current.bio,
                    stats = stats,
                    onFollowers = { nav.userList(current.id, UserListType.FOLLOWERS) },
                    onFollowing = { nav.userList(current.id, UserListType.FOLLOWING) },
                    modifier = Modifier.padding(16.dp),
                    trailing = {
                        IconButton(onClick = nav::editProfile) {
                            Icon(Icons.Filled.Edit, contentDescription = stringResource(R.string.edit_profile_title))
                        }
                    },
                )
                MembershipCard(current, onClick = nav::paywall)
                Spacer(Modifier.height(8.dp))
                MenuItem(Icons.Filled.Upload, stringResource(R.string.me_uploads)) { nav.myList(MyListType.UPLOADS) }
                MenuItem(Icons.Filled.Favorite, stringResource(R.string.me_favorites)) { nav.myList(MyListType.FAVORITES) }
                MenuItem(Icons.Filled.ThumbUp, stringResource(R.string.me_likes)) { nav.myList(MyListType.LIKES) }
                MenuItem(Icons.Filled.Download, stringResource(R.string.me_downloads)) { nav.myList(MyListType.DOWNLOADS) }
                HorizontalDivider(Modifier.padding(vertical = 4.dp))
                MenuItem(Icons.Filled.ShoppingBag, stringResource(R.string.purchases_title), nav::purchases)
                MenuItem(Icons.Filled.AccountBalanceWallet, stringResource(R.string.earnings_title), nav::earnings)
                MenuItem(Icons.Filled.Star, stringResource(R.string.paywall_title), nav::paywall)
            }
            HorizontalDivider(Modifier.padding(vertical = 4.dp))
            MenuItem(Icons.Filled.Settings, stringResource(R.string.settings_title), nav::settings)
        }
    }
}

@Composable
private fun LoggedOutCard(onLogin: () -> Unit) {
    Card(
        modifier = Modifier
            .fillMaxWidth()
            .padding(16.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(stringResource(R.string.me_login_prompt), style = MaterialTheme.typography.titleMedium)
            Text(
                stringResource(R.string.me_login_hint),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(onClick = onLogin) { Text(stringResource(R.string.action_login)) }
        }
    }
}

@Composable
private fun MembershipCard(me: Me, onClick: () -> Unit) {
    Card(
        onClick = onClick,
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp),
    ) {
        ListItem(
            leadingContent = { Icon(Icons.Filled.WorkspacePremium, contentDescription = null) },
            headlineContent = {
                Text(
                    stringResource(if (me.membership.active) R.string.membership_active else R.string.membership_inactive),
                )
            },
            supportingContent = {
                val expires = me.membership.expiresAt
                Text(
                    if (me.membership.active && expires != null) {
                        stringResource(R.string.membership_expires, formatDate(expires))
                    } else {
                        stringResource(R.string.membership_pitch)
                    },
                )
            },
        )
    }
}

@Composable
private fun MenuItem(icon: ImageVector, label: String, onClick: () -> Unit) {
    ListItem(
        modifier = Modifier.clickable(onClick = onClick),
        leadingContent = { Icon(icon, contentDescription = null) },
        headlineContent = { Text(label) },
        trailingContent = { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null) },
    )
}
