package com.tempforai.wallpaper.ui.settings

import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material.icons.filled.DeleteForever
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.PrivacyTip
import androidx.compose.material.icons.filled.CleaningServices
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.BuildConfig
import com.tempforai.wallpaper.MainActivity
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.Routes
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.common.findActivity
import com.tempforai.wallpaper.ui.components.BackButton

private enum class SettingsDialog { ABOUT, PRIVACY, DELETE, LOGOUT }

@Composable
fun SettingsScreen(nav: AppNavigator) {
    val vm = containerViewModel(key = "settings") { c -> SettingsViewModel(c) }
    val state by vm.state.collectAsStateWithLifecycle()
    val loggedIn by vm.loggedIn.collectAsStateWithLifecycle()
    val serverUrl by vm.serverUrl.collectAsStateWithLifecycle()
    val isMock by vm.isMock.collectAsStateWithLifecycle()
    val context = LocalContext.current
    var dialog by rememberSaveable { mutableStateOf<SettingsDialog?>(null) }
    CollectMessages(vm.messages)

    LaunchedEffect(vm) {
        vm.events.collect { event ->
            when (event) {
                SettingsEvent.Restart -> {
                    val activity = context.findActivity()
                    if (activity != null) {
                        val intent = Intent(activity, MainActivity::class.java)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                        activity.startActivity(intent)
                        activity.finish()
                    }
                }
                SettingsEvent.SignedOut -> nav.topLevel(Routes.ME)
            }
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.settings_title)) },
                navigationIcon = { BackButton(nav::back) },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .fillMaxSize()
                .imePadding()
                .verticalScroll(rememberScrollState()),
        ) {
            SectionTitle(stringResource(R.string.settings_server))
            Column(
                modifier = Modifier.padding(horizontal = 16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = if (isMock) {
                        stringResource(R.string.settings_server_current_demo)
                    } else {
                        stringResource(R.string.settings_server_current, serverUrl.orEmpty())
                    },
                    style = MaterialTheme.typography.bodyMedium,
                )
                OutlinedTextField(
                    value = state.serverInput,
                    onValueChange = vm::setServerInput,
                    label = { Text(stringResource(R.string.field_server_url)) },
                    placeholder = { Text("http://10.0.2.2:8080") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Done),
                    supportingText = {
                        val result = state.testResult
                        Text(
                            when (result) {
                                true -> stringResource(R.string.server_test_ok)
                                false -> stringResource(R.string.server_test_failed)
                                null -> stringResource(R.string.settings_server_hint)
                            },
                            color = when (result) {
                                true -> MaterialTheme.colorScheme.primary
                                false -> MaterialTheme.colorScheme.error
                                null -> MaterialTheme.colorScheme.onSurfaceVariant
                            },
                        )
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    OutlinedButton(onClick = vm::testServer, enabled = !state.testing && state.serverInput.isNotEmpty()) {
                        Text(stringResource(R.string.action_test_server))
                    }
                    Button(onClick = vm::saveServer, enabled = !state.busy) {
                        Text(stringResource(R.string.action_save))
                    }
                    if (!isMock) {
                        TextButton(onClick = vm::useDemo, enabled = !state.busy) {
                            Text(stringResource(R.string.action_use_demo))
                        }
                    }
                    if (state.testing || state.busy) {
                        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    }
                }
                Text(
                    stringResource(R.string.settings_server_note),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            HorizontalDivider(Modifier.padding(vertical = 8.dp))

            SettingsItem(Icons.Filled.CleaningServices, stringResource(R.string.settings_clear_cache)) {
                vm.clearCache(context)
            }
            SettingsItem(Icons.Filled.Info, stringResource(R.string.settings_about)) { dialog = SettingsDialog.ABOUT }
            SettingsItem(Icons.Filled.PrivacyTip, stringResource(R.string.settings_privacy)) { dialog = SettingsDialog.PRIVACY }

            if (loggedIn) {
                HorizontalDivider(Modifier.padding(vertical = 8.dp))
                SettingsItem(Icons.AutoMirrored.Filled.Logout, stringResource(R.string.action_logout)) {
                    dialog = SettingsDialog.LOGOUT
                }
                SettingsItem(
                    Icons.Filled.DeleteForever,
                    stringResource(R.string.settings_delete_account),
                    danger = true,
                ) { dialog = SettingsDialog.DELETE }
            }
        }
    }

    when (dialog) {
        SettingsDialog.ABOUT -> InfoDialog(
            title = stringResource(R.string.settings_about),
            text = stringResource(R.string.about_text, BuildConfig.VERSION_NAME),
            onDismiss = { dialog = null },
        )
        SettingsDialog.PRIVACY -> InfoDialog(
            title = stringResource(R.string.settings_privacy),
            text = stringResource(R.string.privacy_text),
            onDismiss = { dialog = null },
        )
        SettingsDialog.LOGOUT -> ConfirmDialog(
            title = stringResource(R.string.action_logout),
            text = stringResource(R.string.logout_confirm),
            confirm = stringResource(R.string.action_logout),
            onConfirm = {
                dialog = null
                vm.logout()
            },
            onDismiss = { dialog = null },
        )
        SettingsDialog.DELETE -> ConfirmDialog(
            title = stringResource(R.string.settings_delete_account),
            text = stringResource(R.string.delete_account_confirm),
            confirm = stringResource(R.string.action_delete),
            onConfirm = {
                dialog = null
                vm.deleteAccount()
            },
            onDismiss = { dialog = null },
        )
        null -> Unit
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(start = 16.dp, top = 16.dp, bottom = 8.dp),
    )
}

@Composable
private fun SettingsItem(icon: ImageVector, label: String, danger: Boolean = false, onClick: () -> Unit) {
    val color = if (danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface
    ListItem(
        modifier = Modifier.clickable(onClick = onClick),
        leadingContent = { Icon(icon, contentDescription = null, tint = color) },
        headlineContent = { Text(label, color = color) },
    )
}

@Composable
private fun InfoDialog(title: String, text: String, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) { Text(text) }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_ok)) } },
    )
}

@Composable
private fun ConfirmDialog(title: String, text: String, confirm: String, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { Text(text) },
        confirmButton = {
            TextButton(onClick = onConfirm) { Text(confirm, color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) } },
    )
}
