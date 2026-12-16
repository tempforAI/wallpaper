package com.tempforai.wallpaper.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.material3.Button
import androidx.compose.material3.ListItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.model.UserProfile

@Composable
fun UserRow(
    user: UserProfile,
    onClick: () -> Unit,
    onToggleFollow: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    ListItem(
        modifier = modifier.clickable(onClick = onClick),
        leadingContent = { UserAvatar(url = user.avatarUrl, name = user.displayName) },
        headlineContent = { Text(user.displayName, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = {
            Text(
                text = user.bio.ifBlank { stringResource(R.string.user_stats_short, user.stats.followers, user.stats.wallpapers) },
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        },
        trailingContent = if (onToggleFollow != null && !user.viewer.isSelf) {
            {
                if (user.viewer.following) {
                    OutlinedButton(onClick = onToggleFollow) { Text(stringResource(R.string.action_unfollow)) }
                } else {
                    Button(onClick = onToggleFollow) { Text(stringResource(R.string.action_follow)) }
                }
            }
        } else {
            null
        },
    )
}
