package com.tempforai.wallpaper.ui.category

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.background
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.asString
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.common.toUiText
import com.tempforai.wallpaper.ui.components.CenteredLoading
import com.tempforai.wallpaper.ui.components.CenteredMessage
import com.tempforai.wallpaper.ui.components.WallpaperImage

@Composable
fun CategoriesScreen(nav: AppNavigator) {
    val vm = containerViewModel { c -> CategoriesViewModel({ c.repository }) }
    val state by vm.state.collectAsStateWithLifecycle()
    CollectMessages(vm.messages)

    Scaffold(topBar = { TopAppBar(title = { Text(stringResource(R.string.nav_categories)) }) }) { padding ->
        val error = state.error
        when {
            state.loading && state.categories.isEmpty() -> CenteredLoading(Modifier.padding(padding))
            error != null && state.categories.isEmpty() -> CenteredMessage(
                text = error.toUiText().asString(),
                modifier = Modifier.padding(padding),
                action = { Button(onClick = vm::load) { Text(stringResource(R.string.action_retry)) } },
            )
            else -> LazyVerticalGrid(
                columns = GridCells.Adaptive(150.dp),
                modifier = Modifier
                    .padding(padding)
                    .fillMaxSize(),
                contentPadding = PaddingValues(12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items(state.categories, key = { it.id }) { category ->
                    Card(
                        onClick = { nav.browseCategory(category.slug, category.name) },
                        shape = RoundedCornerShape(12.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .aspectRatio(1.5f),
                        ) {
                            WallpaperImage(
                                url = category.coverUrl,
                                contentDescription = category.name,
                                modifier = Modifier.matchParentSize(),
                            )
                            Box(
                                modifier = Modifier
                                    .matchParentSize()
                                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.6f)))),
                            )
                            Text(
                                text = category.name,
                                color = Color.White,
                                style = MaterialTheme.typography.titleMedium,
                                modifier = Modifier
                                    .align(Alignment.BottomStart)
                                    .padding(10.dp),
                            )
                        }
                    }
                }
                if (state.tags.isNotEmpty()) {
                    item(key = "tags-title", span = { GridItemSpan(maxLineSpan) }) {
                        Text(
                            text = stringResource(R.string.popular_tags),
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.padding(top = 12.dp),
                        )
                    }
                    item(key = "tags", span = { GridItemSpan(maxLineSpan) }) {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            state.tags.forEach { tag ->
                                AssistChip(onClick = { nav.browseTag(tag.name) }, label = { Text("#${tag.name}") })
                            }
                        }
                    }
                }
            }
        }
    }
}
