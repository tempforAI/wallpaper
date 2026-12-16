package com.tempforai.wallpaper.ui.detail

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Flag
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.model.Comment
import com.tempforai.wallpaper.ui.common.relativeTime
import com.tempforai.wallpaper.ui.components.PagingFooter
import com.tempforai.wallpaper.ui.components.ReportDialog
import com.tempforai.wallpaper.ui.components.UserAvatar

@Composable
fun CommentsSheet(vm: DetailViewModel, onDismiss: () -> Unit, onUser: (String) -> Unit) {
    val comments by vm.comments.collectAsStateWithLifecycle()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var draft by rememberSaveable { mutableStateOf("") }
    var replyTo by remember { mutableStateOf<Comment?>(null) }
    var reporting by remember { mutableStateOf<Comment?>(null) }
    val listState = rememberLazyListState()

    val nearEnd by remember(listState) {
        derivedStateOf {
            val info = listState.layoutInfo
            val last = info.visibleItemsInfo.lastOrNull()?.index ?: -1
            info.totalItemsCount > 0 && last >= info.totalItemsCount - 4
        }
    }
    LaunchedEffect(nearEnd, comments.items.size) {
        if (nearEnd) vm.loadMoreComments()
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.85f)
                .imePadding(),
        ) {
            Text(
                text = stringResource(R.string.comments_title),
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            )
            HorizontalDivider()
            LazyColumn(
                state = listState,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            ) {
                items(comments.items, key = { it.id }) { comment ->
                    CommentRow(
                        comment = comment,
                        parent = comment.parentId?.let { pid -> comments.items.firstOrNull { it.id == pid } },
                        onUser = onUser,
                        onReply = { replyTo = comment },
                        onDelete = { vm.deleteComment(comment) },
                        onReport = { reporting = comment },
                    )
                }
                item(key = "footer") {
                    PagingFooter(
                        state = comments,
                        onRetry = vm::retryComments,
                        emptyText = stringResource(R.string.empty_comments),
                    )
                }
            }
            HorizontalDivider()
            val reply = replyTo
            if (reply != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 16.dp, end = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = stringResource(R.string.replying_to, reply.user?.displayName.orEmpty()),
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.weight(1f),
                    )
                    IconButton(onClick = { replyTo = null }) {
                        Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.cd_cancel_reply))
                    }
                }
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                OutlinedTextField(
                    value = draft,
                    onValueChange = { if (it.length <= DetailViewModel.MAX_COMMENT) draft = it },
                    placeholder = { Text(stringResource(R.string.comment_hint)) },
                    modifier = Modifier
                        .weight(1f)
                        .heightIn(max = 140.dp),
                )
                IconButton(
                    onClick = {
                        vm.postComment(draft, replyTo?.id) {
                            draft = ""
                            replyTo = null
                        }
                    },
                    enabled = draft.isNotBlank(),
                ) {
                    Icon(Icons.AutoMirrored.Filled.Send, contentDescription = stringResource(R.string.cd_send))
                }
            }
        }
    }

    val target = reporting
    if (target != null) {
        ReportDialog(
            onDismiss = { reporting = null },
            onSubmit = { reason ->
                reporting = null
                vm.reportComment(target, reason)
            },
        )
    }
}

@Composable
private fun CommentRow(
    comment: Comment,
    parent: Comment?,
    onUser: (String) -> Unit,
    onReply: () -> Unit,
    onDelete: () -> Unit,
    onReport: () -> Unit,
) {
    val user = comment.user
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = if (comment.parentId != null) 40.dp else 16.dp, end = 8.dp, top = 10.dp),
    ) {
        Box(modifier = Modifier.clickable(enabled = user != null) { user?.let { onUser(it.id) } }) {
            UserAvatar(url = user?.avatarUrl, name = user?.displayName.orEmpty(), size = 32.dp)
        }
        Spacer(Modifier.width(10.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = user?.displayName.orEmpty(),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            val body = if (parent?.user != null) {
                stringResource(R.string.reply_prefix, parent.user.displayName) + comment.body
            } else {
                comment.body
            }
            Text(text = body, style = MaterialTheme.typography.bodyMedium)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = relativeTime(comment.createdAt),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                TextButton(onClick = onReply) { Text(stringResource(R.string.action_reply)) }
            }
        }
        if (comment.canDelete) {
            IconButton(onClick = onDelete) {
                Icon(Icons.Filled.Delete, contentDescription = stringResource(R.string.cd_delete_comment))
            }
        } else {
            IconButton(onClick = onReport) {
                Icon(Icons.Filled.Flag, contentDescription = stringResource(R.string.cd_report_comment))
            }
        }
    }
}
