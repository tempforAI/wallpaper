package com.tempforai.wallpaper.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.staggeredgrid.LazyStaggeredGridState
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridItemSpan
import androidx.compose.foundation.lazy.staggeredgrid.items
import androidx.compose.foundation.lazy.staggeredgrid.rememberLazyStaggeredGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.billing.PriceFormatter
import com.tempforai.wallpaper.data.model.AccessLevel
import com.tempforai.wallpaper.data.model.Wallpaper
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.data.model.WallpaperStatus
import com.tempforai.wallpaper.data.paging.PagingState
import com.tempforai.wallpaper.ui.common.toUiText
import com.tempforai.wallpaper.ui.common.asString

@Composable
fun WallpaperImage(
    url: String?,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    contentScale: ContentScale = ContentScale.Crop,
) {
    AsyncImage(
        model = url,
        contentDescription = contentDescription,
        contentScale = contentScale,
        modifier = modifier.background(MaterialTheme.colorScheme.surfaceVariant),
    )
}

@Composable
fun UserAvatar(
    url: String?,
    name: String,
    modifier: Modifier = Modifier,
    size: Dp = 40.dp,
) {
    Box(
        modifier = modifier
            .size(size)
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.primaryContainer),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = name.take(1).uppercase(),
            color = MaterialTheme.colorScheme.onPrimaryContainer,
            fontSize = (size.value * 0.42f).sp,
            fontWeight = FontWeight.SemiBold,
        )
        if (!url.isNullOrEmpty()) {
            AsyncImage(
                model = url,
                contentDescription = stringResource(R.string.cd_avatar, name),
                contentScale = ContentScale.Crop,
                modifier = Modifier.matchParentSize(),
            )
        }
    }
}

@Composable
fun SmallBadge(text: String, modifier: Modifier = Modifier, container: Color = Color.Black.copy(alpha = 0.55f)) {
    Surface(color = container, shape = RoundedCornerShape(6.dp), modifier = modifier) {
        Text(
            text = text,
            color = Color.White,
            style = MaterialTheme.typography.labelSmall,
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
        )
    }
}

@Composable
fun kindLabel(kind: WallpaperKind): String = when (kind) {
    WallpaperKind.STATIC -> stringResource(R.string.kind_static)
    WallpaperKind.LIVE -> stringResource(R.string.kind_live)
    WallpaperKind.DYNAMIC -> stringResource(R.string.kind_dynamic)
}

@Composable
fun accessLabel(wallpaper: Wallpaper): String? = when (wallpaper.access) {
    AccessLevel.FREE -> null
    AccessLevel.MEMBERSHIP -> stringResource(R.string.access_membership)
    AccessLevel.PAID -> wallpaper.price?.let { PriceFormatter.format(it.amountCents, it.currency) }
        ?: stringResource(R.string.access_paid)
}

@Composable
fun statusLabel(status: WallpaperStatus): String = when (status) {
    WallpaperStatus.PENDING -> stringResource(R.string.status_pending)
    WallpaperStatus.APPROVED -> stringResource(R.string.status_approved)
    WallpaperStatus.REJECTED -> stringResource(R.string.status_rejected)
    WallpaperStatus.REMOVED -> stringResource(R.string.status_removed)
}

@Composable
fun WallpaperCard(
    wallpaper: Wallpaper,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    showStatus: Boolean = false,
) {
    Card(onClick = onClick, modifier = modifier.fillMaxWidth(), shape = RoundedCornerShape(12.dp)) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(wallpaper.aspectRatio),
        ) {
            WallpaperImage(
                url = wallpaper.thumbnailUrl ?: wallpaper.previewUrl,
                contentDescription = wallpaper.title,
                modifier = Modifier.matchParentSize(),
            )
            Row(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(6.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (wallpaper.kind != WallpaperKind.STATIC) SmallBadge(kindLabel(wallpaper.kind))
                accessLabel(wallpaper)?.let {
                    SmallBadge(it, container = MaterialTheme.colorScheme.primary.copy(alpha = 0.85f))
                }
            }
            if (showStatus && wallpaper.status != WallpaperStatus.APPROVED) {
                val color = when (wallpaper.status) {
                    WallpaperStatus.REJECTED, WallpaperStatus.REMOVED -> MaterialTheme.colorScheme.error
                    else -> MaterialTheme.colorScheme.tertiary
                }
                SmallBadge(
                    text = statusLabel(wallpaper.status),
                    container = color,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(6.dp),
                )
            }
        }
        Column(Modifier.padding(horizontal = 10.dp, vertical = 8.dp)) {
            Text(
                text = wallpaper.title,
                style = MaterialTheme.typography.titleSmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = wallpaper.creator?.displayName.orEmpty(),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Icon(
                    Icons.Filled.Favorite,
                    contentDescription = null,
                    modifier = Modifier.size(12.dp),
                    tint = if (wallpaper.viewer.liked) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.width(2.dp))
                Text(
                    text = wallpaper.stats.likes.toString(),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (showStatus && wallpaper.status == WallpaperStatus.REJECTED && !wallpaper.rejectReason.isNullOrBlank()) {
                Spacer(Modifier.height(4.dp))
                Text(
                    text = stringResource(R.string.reject_reason, wallpaper.rejectReason.orEmpty()),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                )
            }
        }
    }
}

@Composable
fun <T> PagingFooter(
    state: PagingState<T>,
    onRetry: () -> Unit,
    emptyText: String,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(vertical = 16.dp),
        contentAlignment = Alignment.Center,
    ) {
        val error = state.error
        when {
            state.isLoading && !state.isRefreshing -> CircularProgressIndicator(modifier = Modifier.size(28.dp))
            error != null -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(
                    text = error.toUiText().asString(),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.error,
                    textAlign = TextAlign.Center,
                )
                TextButton(onClick = onRetry) { Text(stringResource(R.string.action_retry)) }
            }
            state.isEmpty -> Text(
                text = emptyText,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            state.endReached && state.items.isNotEmpty() -> Text(
                text = stringResource(R.string.paging_end),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/** Calls [onLoadMore] when the last visible item is close to the end of the grid. */
@Composable
fun InfiniteScrollEffect(gridState: LazyStaggeredGridState, itemCount: Int, onLoadMore: () -> Unit) {
    val currentOnLoadMore by rememberUpdatedState(onLoadMore)
    val nearEnd by remember(gridState) {
        derivedStateOf {
            val info = gridState.layoutInfo
            val last = info.visibleItemsInfo.lastOrNull()?.index ?: -1
            info.totalItemsCount > 0 && last >= info.totalItemsCount - PREFETCH_DISTANCE
        }
    }
    LaunchedEffect(nearEnd, itemCount) {
        if (nearEnd) currentOnLoadMore()
    }
}

private const val PREFETCH_DISTANCE = 6

@Composable
fun WallpaperGrid(
    state: PagingState<Wallpaper>,
    onLoadMore: () -> Unit,
    onRetry: () -> Unit,
    onClick: (Wallpaper) -> Unit,
    emptyText: String,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(12.dp),
    showStatus: Boolean = false,
    gridState: LazyStaggeredGridState = rememberLazyStaggeredGridState(),
    header: (@Composable () -> Unit)? = null,
) {
    LazyVerticalStaggeredGrid(
        columns = StaggeredGridCells.Adaptive(150.dp),
        modifier = modifier.fillMaxSize(),
        state = gridState,
        contentPadding = contentPadding,
        verticalItemSpacing = 10.dp,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (header != null) {
            item(key = "header", span = StaggeredGridItemSpan.FullLine) { header() }
        }
        items(state.items, key = { it.id }) { wallpaper ->
            WallpaperCard(wallpaper = wallpaper, onClick = { onClick(wallpaper) }, showStatus = showStatus)
        }
        item(key = "footer", span = StaggeredGridItemSpan.FullLine) {
            PagingFooter(state = state, onRetry = onRetry, emptyText = emptyText)
        }
    }
    InfiniteScrollEffect(gridState, state.items.size, onLoadMore)
}

@Composable
fun BackButton(onBack: () -> Unit) {
    IconButton(onClick = onBack) {
        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.cd_back))
    }
}

@Composable
fun DemoBadge(modifier: Modifier = Modifier) {
    Surface(
        color = MaterialTheme.colorScheme.tertiaryContainer,
        shape = RoundedCornerShape(50),
        modifier = modifier,
    ) {
        Text(
            text = stringResource(R.string.demo_badge),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onTertiaryContainer,
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
        )
    }
}

@Composable
fun CenteredLoading(modifier: Modifier = Modifier) {
    Box(modifier = modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        CircularProgressIndicator()
    }
}

@Composable
fun CenteredMessage(text: String, modifier: Modifier = Modifier, action: (@Composable () -> Unit)? = null) {
    Column(
        modifier = modifier
            .fillMaxSize()
            .padding(32.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.bodyLarge,
            textAlign = TextAlign.Center,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (action != null) {
            Spacer(Modifier.height(12.dp))
            action()
        }
    }
}

/** [InfiniteScrollEffect] for plain lazy lists. */
@Composable
fun ListInfiniteScrollEffect(listState: LazyListState, itemCount: Int, onLoadMore: () -> Unit) {
    val currentOnLoadMore by rememberUpdatedState(onLoadMore)
    val nearEnd by remember(listState) {
        derivedStateOf {
            val info = listState.layoutInfo
            val last = info.visibleItemsInfo.lastOrNull()?.index ?: -1
            info.totalItemsCount > 0 && last >= info.totalItemsCount - 4
        }
    }
    LaunchedEffect(nearEnd, itemCount) {
        if (nearEnd) currentOnLoadMore()
    }
}
