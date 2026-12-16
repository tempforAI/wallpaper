package com.tempforai.wallpaper.ui.detail

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Comment
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Wallpaper
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.billing.PriceFormatter
import com.tempforai.wallpaper.data.model.AccessLevel
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.LocalAppContainer
import com.tempforai.wallpaper.ui.common.LocalSnackbarHostState
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.common.findActivity
import com.tempforai.wallpaper.ui.common.toUiText
import com.tempforai.wallpaper.ui.common.asString
import com.tempforai.wallpaper.ui.components.CenteredLoading
import com.tempforai.wallpaper.ui.components.CenteredMessage
import com.tempforai.wallpaper.ui.components.ReportDialog
import com.tempforai.wallpaper.ui.components.SmallBadge
import com.tempforai.wallpaper.ui.components.UserAvatar
import com.tempforai.wallpaper.ui.components.WallpaperImage
import com.tempforai.wallpaper.ui.components.accessLabel
import com.tempforai.wallpaper.ui.components.kindLabel
import com.tempforai.wallpaper.wallpaper.ApplyTarget

@Composable
fun DetailScreen(nav: AppNavigator, wallpaperId: String) {
    val container = LocalAppContainer.current
    val vm = containerViewModel(key = "detail-$wallpaperId") { c -> DetailViewModel(c, wallpaperId) }
    val state by vm.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val snackbar = LocalSnackbarHostState.current
    CollectMessages(vm.messages)

    var showApplyDialog by rememberSaveable { mutableStateOf(false) }
    var showInfo by rememberSaveable { mutableStateOf(false) }
    var showComments by rememberSaveable { mutableStateOf(false) }
    var showReport by rememberSaveable { mutableStateOf(false) }
    var showPurchase by rememberSaveable { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }

    val storagePermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) vm.saveToGallery() else vm.onStoragePermissionDenied()
    }
    val onSave = {
        val needsPermission = container.gallerySaver.needsLegacyPermission &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            PackageManager.PERMISSION_GRANTED
        if (needsPermission) storagePermission.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE) else vm.saveToGallery()
    }

    LaunchedEffect(vm) {
        vm.events.collect { event ->
            when (event) {
                DetailEvent.RequireLogin -> nav.auth()
                DetailEvent.OpenPaywall -> nav.paywall()
                DetailEvent.ShowPurchaseSheet -> showPurchase = true
                is DetailEvent.LaunchLivePicker -> {
                    val launched = try {
                        context.startActivity(event.intent)
                        true
                    } catch (_: ActivityNotFoundException) {
                        try {
                            context.startActivity(event.fallback)
                            true
                        } catch (_: ActivityNotFoundException) {
                            false
                        }
                    }
                    if (launched) {
                        snackbar.showSnackbar(context.getString(R.string.msg_live_choose))
                    } else {
                        vm.onLivePickerUnavailable()
                    }
                }
            }
        }
    }

    // Returning from the paywall or the login screen may change entitlement.
    val me by container.session.me.collectAsStateWithLifecycle()
    LaunchedEffect(me?.membership?.active, me?.id) {
        if (state.wallpaper != null) vm.refreshWallpaper()
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black),
    ) {
        val wallpaper = state.wallpaper
        val error = state.error
        when {
            wallpaper != null -> DetailContent(
                wallpaper = wallpaper,
                state = state,
                onBack = nav::back,
                onCreator = { id -> nav.user(id) },
                onFollow = vm::toggleFollow,
                onLike = vm::toggleLike,
                onFavorite = vm::toggleFavorite,
                onComments = {
                    vm.openComments()
                    showComments = true
                },
                onSave = onSave,
                onApply = {
                    if (wallpaper.kind == WallpaperKind.LIVE) vm.apply(ApplyTarget.BOTH) else showApplyDialog = true
                },
                onUnlock = vm::unlock,
                onInfo = { showInfo = true },
                menu = {
                    Box {
                        IconButton(onClick = { menuOpen = true }) {
                            Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.cd_more), tint = Color.White)
                        }
                        DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.action_report)) },
                                onClick = {
                                    menuOpen = false
                                    showReport = true
                                },
                            )
                        }
                    }
                },
            )
            state.loading -> CenteredLoading()
            error != null -> CenteredMessage(
                text = error.toUiText().asString(),
                action = { Button(onClick = vm::load) { Text(stringResource(R.string.action_retry)) } },
            )
        }
        if (wallpaper == null) {
            IconButton(
                onClick = nav::back,
                modifier = Modifier
                    .statusBarsPadding()
                    .padding(4.dp),
            ) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.cd_back), tint = Color.White)
            }
        }
    }

    if (showApplyDialog) {
        ApplyTargetDialog(
            onDismiss = { showApplyDialog = false },
            onSelect = { target ->
                showApplyDialog = false
                vm.apply(target)
            },
        )
    }
    if (showReport) {
        ReportDialog(
            onDismiss = { showReport = false },
            onSubmit = { reason ->
                showReport = false
                vm.report(reason)
            },
        )
    }
    val current = state.wallpaper
    if (showInfo && current != null) {
        InfoSheet(
            wallpaper = current,
            related = state.related,
            onDismiss = { showInfo = false },
            onTag = { tag ->
                showInfo = false
                nav.browseTag(tag)
            },
            onRelated = { id ->
                showInfo = false
                nav.detail(id)
            },
        )
    }
    if (showComments) {
        CommentsSheet(vm = vm, onDismiss = { showComments = false }, onUser = { id -> nav.user(id) })
    }
    if (showPurchase && current != null) {
        PurchaseSheet(
            wallpaper = current,
            busy = state.busy == BusyAction.PURCHASING,
            onDismiss = { showPurchase = false },
            onBuy = {
                val activity = context.findActivity()
                if (activity != null) vm.purchase(activity)
                showPurchase = false
            },
        )
    }
}

@Composable
private fun DetailContent(
    wallpaper: Wallpaper,
    state: DetailUiState,
    onBack: () -> Unit,
    onCreator: (String) -> Unit,
    onFollow: () -> Unit,
    onLike: () -> Unit,
    onFavorite: () -> Unit,
    onComments: () -> Unit,
    onSave: () -> Unit,
    onApply: () -> Unit,
    onUnlock: () -> Unit,
    onInfo: () -> Unit,
    menu: @Composable () -> Unit,
) {
    Box(Modifier.fillMaxSize()) {
        WallpaperImage(
            url = wallpaper.previewUrl ?: wallpaper.thumbnailUrl,
            contentDescription = wallpaper.title,
            modifier = Modifier.fillMaxSize(),
        )
        val videoUrl = wallpaper.previewVideoUrl
        if (wallpaper.kind == WallpaperKind.LIVE && videoUrl != null) {
            LoopingVideoPlayer(url = videoUrl, modifier = Modifier.fillMaxSize())
        }

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.5f), Color.Transparent)))
                .statusBarsPadding()
                .padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.cd_back), tint = Color.White)
            }
            Spacer(Modifier.weight(1f))
            IconButton(onClick = onInfo) {
                Icon(Icons.Filled.Info, contentDescription = stringResource(R.string.cd_info), tint = Color.White)
            }
            menu()
        }

        Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.8f))))
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    text = wallpaper.title,
                    style = MaterialTheme.typography.titleLarge,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                SmallBadge(kindLabel(wallpaper.kind))
                accessLabel(wallpaper)?.let { SmallBadge(it, container = MaterialTheme.colorScheme.primary) }
            }
            Spacer(Modifier.height(10.dp))
            wallpaper.creator?.let { creator ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Row(
                        modifier = Modifier
                            .weight(1f)
                            .clickable { onCreator(creator.id) },
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        UserAvatar(url = creator.avatarUrl, name = creator.displayName, size = 36.dp)
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = creator.displayName,
                            color = Color.White,
                            style = MaterialTheme.typography.titleSmall,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    val profile = state.creator
                    if (profile != null && !profile.viewer.isSelf) {
                        if (profile.viewer.following) {
                            OutlinedButton(onClick = onFollow, enabled = !state.followBusy) {
                                Text(stringResource(R.string.action_unfollow), color = Color.White)
                            }
                        } else {
                            Button(onClick = onFollow, enabled = !state.followBusy) {
                                Text(stringResource(R.string.action_follow))
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(12.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ActionIcon(
                    icon = if (wallpaper.viewer.liked) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder,
                    label = wallpaper.stats.likes.toString(),
                    contentDescription = stringResource(if (wallpaper.viewer.liked) R.string.cd_unlike else R.string.cd_like),
                    tint = if (wallpaper.viewer.liked) MaterialTheme.colorScheme.primary else Color.White,
                    onClick = onLike,
                )
                ActionIcon(
                    icon = if (wallpaper.viewer.favorited) Icons.Filled.Bookmark else Icons.Filled.BookmarkBorder,
                    label = wallpaper.stats.favorites.toString(),
                    contentDescription = stringResource(if (wallpaper.viewer.favorited) R.string.cd_unfavorite else R.string.cd_favorite),
                    tint = if (wallpaper.viewer.favorited) MaterialTheme.colorScheme.primary else Color.White,
                    onClick = onFavorite,
                )
                ActionIcon(
                    icon = Icons.AutoMirrored.Filled.Comment,
                    label = wallpaper.stats.comments.toString(),
                    contentDescription = stringResource(R.string.cd_comments),
                    onClick = onComments,
                )
                ActionIcon(
                    icon = Icons.Filled.Download,
                    label = wallpaper.stats.downloads.toString(),
                    contentDescription = stringResource(R.string.cd_save_gallery),
                    onClick = if (wallpaper.viewer.entitled) onSave else onUnlock,
                    enabled = state.busy == null,
                )
                if (wallpaper.viewer.entitled) {
                    Button(onClick = onApply, enabled = state.busy == null) {
                        Icon(Icons.Filled.Wallpaper, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(stringResource(R.string.action_apply))
                    }
                } else {
                    Button(
                        onClick = onUnlock,
                        enabled = state.busy == null,
                        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.tertiary),
                    ) {
                        Icon(Icons.Filled.Lock, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(
                            stringResource(
                                if (wallpaper.access == AccessLevel.MEMBERSHIP) R.string.action_unlock_member else R.string.action_unlock_buy,
                            ),
                        )
                    }
                }
            }
            val busy = state.busy
            if (busy != null) {
                Spacer(Modifier.height(10.dp))
                Text(
                    text = stringResource(
                        when (busy) {
                            BusyAction.APPLYING -> R.string.busy_applying
                            BusyAction.SAVING -> R.string.busy_saving
                            BusyAction.DOWNLOADING_VIDEO -> R.string.busy_downloading_video
                            BusyAction.PURCHASING -> R.string.busy_purchasing
                        },
                    ),
                    color = Color.White,
                    style = MaterialTheme.typography.bodySmall,
                )
                Spacer(Modifier.height(4.dp))
                val progress = state.progress
                if (progress != null) {
                    LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
                } else {
                    LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                }
            }
        }
    }
}

@Composable
private fun ActionIcon(
    icon: ImageVector,
    label: String,
    contentDescription: String,
    onClick: () -> Unit,
    tint: Color = Color.White,
    enabled: Boolean = true,
) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        IconButton(onClick = onClick, enabled = enabled) {
            Icon(icon, contentDescription = contentDescription, tint = tint)
        }
        Text(text = label, color = Color.White, style = MaterialTheme.typography.labelSmall)
    }
}

@Composable
private fun ApplyTargetDialog(onDismiss: () -> Unit, onSelect: (ApplyTarget) -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.apply_title)) },
        text = {
            Column {
                TextButton(onClick = { onSelect(ApplyTarget.HOME) }, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.apply_home))
                }
                TextButton(onClick = { onSelect(ApplyTarget.LOCK) }, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.apply_lock))
                }
                TextButton(onClick = { onSelect(ApplyTarget.BOTH) }, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.apply_both))
                }
            }
        },
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

@Composable
private fun InfoSheet(
    wallpaper: Wallpaper,
    related: List<Wallpaper>,
    onDismiss: () -> Unit,
    onTag: (String) -> Unit,
    onRelated: (String) -> Unit,
) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 24.dp),
        ) {
            Text(wallpaper.title, style = MaterialTheme.typography.titleLarge)
            if (wallpaper.description.isNotBlank()) {
                Spacer(Modifier.height(8.dp))
                Text(wallpaper.description, style = MaterialTheme.typography.bodyMedium)
            }
            Spacer(Modifier.height(8.dp))
            val resolution = if (wallpaper.width > 0 && wallpaper.height > 0) "${wallpaper.width} × ${wallpaper.height}" else ""
            val category = wallpaper.category?.name.orEmpty()
            Text(
                text = listOf(kindLabel(wallpaper.kind), resolution, category).filter { it.isNotBlank() }.joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (wallpaper.tags.isNotEmpty()) {
                Spacer(Modifier.height(8.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(wallpaper.tags) { tag ->
                        AssistChip(onClick = { onTag(tag) }, label = { Text("#$tag") })
                    }
                }
            }
            if (related.isNotEmpty()) {
                Spacer(Modifier.height(16.dp))
                Text(stringResource(R.string.related_title), style = MaterialTheme.typography.titleMedium)
                Spacer(Modifier.height(8.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(related, key = { it.id }) { item ->
                        Column(
                            modifier = Modifier
                                .width(110.dp)
                                .clickable { onRelated(item.id) },
                        ) {
                            WallpaperImage(
                                url = item.thumbnailUrl,
                                contentDescription = item.title,
                                modifier = Modifier
                                    .width(110.dp)
                                    .height(180.dp)
                                    .background(Color.Transparent, RoundedCornerShape(8.dp)),
                            )
                            Text(item.title, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PurchaseSheet(
    wallpaper: Wallpaper,
    busy: Boolean,
    onDismiss: () -> Unit,
    onBuy: () -> Unit,
) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 24.dp)
                .padding(bottom = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(stringResource(R.string.purchase_title), style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.height(12.dp))
            WallpaperImage(
                url = wallpaper.thumbnailUrl,
                contentDescription = wallpaper.title,
                modifier = Modifier
                    .width(120.dp)
                    .height(200.dp),
            )
            Spacer(Modifier.height(12.dp))
            Text(wallpaper.title, style = MaterialTheme.typography.titleMedium)
            val price = wallpaper.price
            if (price != null) {
                Text(
                    text = PriceFormatter.format(price.amountCents, price.currency),
                    style = MaterialTheme.typography.headlineSmall,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
            Spacer(Modifier.height(8.dp))
            Text(
                text = stringResource(R.string.purchase_note),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.height(16.dp))
            Button(onClick = onBuy, enabled = !busy, modifier = Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.action_buy))
            }
        }
    }
}
