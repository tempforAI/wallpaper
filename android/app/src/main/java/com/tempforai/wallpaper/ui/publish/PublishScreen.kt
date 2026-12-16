package com.tempforai.wallpaper.ui.publish

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddPhotoAlternate
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil.compose.AsyncImage
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.billing.PriceFormatter
import com.tempforai.wallpaper.data.model.AccessLevel
import com.tempforai.wallpaper.data.model.WallpaperKind
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.LocalAppContainer
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.components.CenteredMessage
import com.tempforai.wallpaper.ui.components.kindLabel
import com.tempforai.wallpaper.ui.profile.MyListType
import java.util.Locale

@Composable
fun PublishScreen(nav: AppNavigator) {
    val container = LocalAppContainer.current
    val loggedIn by container.session.loggedIn.collectAsStateWithLifecycle()

    Scaffold(topBar = { TopAppBar(title = { Text(stringResource(R.string.publish_title)) }) }) { padding ->
        if (!loggedIn) {
            CenteredMessage(
                text = stringResource(R.string.publish_login_required),
                modifier = Modifier.padding(padding),
                action = { Button(onClick = nav::auth) { Text(stringResource(R.string.action_login)) } },
            )
        } else {
            PublishForm(nav = nav, modifier = Modifier.padding(padding))
        }
    }
}

@Composable
private fun PublishForm(nav: AppNavigator, modifier: Modifier = Modifier) {
    val vm = containerViewModel { c -> PublishViewModel(c) }
    val state by vm.state.collectAsStateWithLifecycle()
    CollectMessages(vm.messages)

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) vm.onMediaPicked(uri)
    }

    LaunchedEffect(state.published) {
        if (state.published) {
            vm.consumePublished()
            nav.myList(MyListType.UPLOADS)
        }
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Card(
            onClick = {
                if (!state.uploading) {
                    picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo))
                }
            },
            shape = RoundedCornerShape(12.dp),
            modifier = Modifier
                .fillMaxWidth()
                .height(220.dp),
        ) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                val media = state.media
                when {
                    state.inspecting -> CircularProgressIndicator()
                    media != null -> AsyncImage(
                        model = media.thumbnail,
                        contentDescription = stringResource(R.string.cd_selected_media),
                        modifier = Modifier.fillMaxSize(),
                    )
                    else -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(
                            Icons.Filled.AddPhotoAlternate,
                            contentDescription = null,
                            modifier = Modifier.size(48.dp),
                        )
                        Spacer(Modifier.height(8.dp))
                        Text(stringResource(R.string.publish_pick))
                        Text(
                            stringResource(R.string.publish_pick_hint),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
        state.media?.let { media ->
            val seconds = media.durationMs?.let { it / 1000.0 }
            val size = String.format(Locale.ROOT, "%.1f MB", media.sizeBytes / 1024.0 / 1024.0)
            val details = buildString {
                append("${media.width} × ${media.height} · $size")
                if (seconds != null) append(String.format(Locale.ROOT, " · %.1fs", seconds))
            }
            Text(details, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }

        OutlinedTextField(
            value = state.title,
            onValueChange = vm::setTitle,
            label = { Text(stringResource(R.string.field_title)) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = state.description,
            onValueChange = vm::setDescription,
            label = { Text(stringResource(R.string.field_description)) },
            minLines = 2,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = state.tags,
            onValueChange = vm::setTags,
            label = { Text(stringResource(R.string.field_tags)) },
            supportingText = { Text(stringResource(R.string.field_tags_hint)) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        SectionTitle(stringResource(R.string.field_kind))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            WallpaperKind.entries.forEach { kind ->
                val enabled = when {
                    state.media == null -> true
                    state.media?.isVideo == true -> kind == WallpaperKind.LIVE
                    else -> kind != WallpaperKind.LIVE
                }
                FilterChip(
                    selected = state.kind == kind,
                    onClick = { vm.setKind(kind) },
                    enabled = enabled,
                    label = { Text(kindLabel(kind)) },
                )
            }
        }

        if (state.categories.isNotEmpty()) {
            SectionTitle(stringResource(R.string.field_category))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                state.categories.forEach { category ->
                    FilterChip(
                        selected = state.categoryId == category.id,
                        onClick = { vm.setCategory(if (state.categoryId == category.id) null else category.id) },
                        label = { Text(category.name) },
                    )
                }
            }
        }

        SectionTitle(stringResource(R.string.field_access))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(
                selected = state.access == AccessLevel.FREE,
                onClick = { vm.setAccess(AccessLevel.FREE) },
                label = { Text(stringResource(R.string.access_free)) },
            )
            FilterChip(
                selected = state.access == AccessLevel.MEMBERSHIP,
                onClick = { vm.setAccess(AccessLevel.MEMBERSHIP) },
                label = { Text(stringResource(R.string.access_membership)) },
            )
            FilterChip(
                selected = state.access == AccessLevel.PAID,
                onClick = { vm.setAccess(AccessLevel.PAID) },
                enabled = state.tiers.isNotEmpty(),
                label = { Text(stringResource(R.string.access_paid)) },
            )
        }
        if (state.access == AccessLevel.PAID) {
            SectionTitle(stringResource(R.string.field_price))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                state.tiers.forEach { tier ->
                    FilterChip(
                        selected = state.priceTier == tier.id,
                        onClick = { vm.setPriceTier(tier.id) },
                        label = { Text(PriceFormatter.format(tier.amountCents, tier.currency)) },
                    )
                }
            }
        }

        Text(
            text = stringResource(R.string.publish_review_note),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )

        if (state.uploading) {
            LinearProgressIndicator(progress = { state.progress }, modifier = Modifier.fillMaxWidth())
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = stringResource(R.string.publish_uploading, (state.progress * 100).toInt()),
                    modifier = Modifier.weight(1f),
                )
                OutlinedButton(onClick = vm::cancelUpload) { Text(stringResource(R.string.action_cancel)) }
            }
        } else {
            Button(
                onClick = vm::publish,
                enabled = state.media != null && !state.inspecting,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text(stringResource(R.string.action_publish))
            }
        }
        Spacer(Modifier.width(1.dp))
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(text, style = MaterialTheme.typography.titleSmall)
}
