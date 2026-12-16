package com.tempforai.wallpaper.ui.auth

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.LocalAppContainer
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.DemoBadge

@Composable
fun AuthScreen(nav: AppNavigator) {
    val container = LocalAppContainer.current
    val vm = containerViewModel { c ->
        AuthViewModel({ c.repository }, c.session, onSignedIn = { c.refreshMe() })
    }
    val state by vm.state.collectAsStateWithLifecycle()
    val isMock by container.isMock.collectAsStateWithLifecycle()
    CollectMessages(vm.messages)

    LaunchedEffect(state.done) {
        if (state.done) nav.back()
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.auth_title)) },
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
            val tabIndex = if (state.mode == AuthMode.PHONE) 0 else 1
            TabRow(selectedTabIndex = tabIndex) {
                Tab(
                    selected = tabIndex == 0,
                    onClick = { vm.setMode(AuthMode.PHONE) },
                    text = { Text(stringResource(R.string.auth_tab_phone)) },
                )
                Tab(
                    selected = tabIndex == 1,
                    onClick = { vm.setMode(AuthMode.EMAIL_LOGIN) },
                    text = { Text(stringResource(R.string.auth_tab_email)) },
                )
            }
            Column(
                modifier = Modifier.padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (isMock) {
                    DemoBadge()
                    Text(
                        text = stringResource(R.string.auth_demo_hint),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                when (state.mode) {
                    AuthMode.PHONE -> PhoneForm(state, vm)
                    AuthMode.EMAIL_LOGIN, AuthMode.EMAIL_REGISTER -> EmailForm(state, vm)
                }
                Spacer(Modifier.height(8.dp))
                Button(
                    onClick = vm::submit,
                    enabled = !state.submitting,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    if (state.submitting) {
                        CircularProgressIndicator(modifier = Modifier.height(18.dp).width(18.dp), strokeWidth = 2.dp)
                    } else {
                        Text(
                            stringResource(
                                if (state.mode == AuthMode.EMAIL_REGISTER) R.string.action_register else R.string.action_login,
                            ),
                        )
                    }
                }
                Text(
                    text = stringResource(R.string.auth_terms),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun PhoneForm(state: AuthUiState, vm: AuthViewModel) {
    OutlinedTextField(
        value = state.phone,
        onValueChange = vm::setPhone,
        label = { Text(stringResource(R.string.field_phone)) },
        placeholder = { Text("13800000000") },
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
        modifier = Modifier.fillMaxWidth(),
    )
    Row(verticalAlignment = Alignment.CenterVertically) {
        OutlinedTextField(
            value = state.code,
            onValueChange = vm::setCode,
            label = { Text(stringResource(R.string.field_code)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
            modifier = Modifier.weight(1f),
        )
        Spacer(Modifier.width(8.dp))
        OutlinedButton(onClick = vm::sendCode, enabled = state.countdown == 0 && !state.sendingCode) {
            Text(
                if (state.countdown > 0) {
                    stringResource(R.string.code_countdown, state.countdown)
                } else {
                    stringResource(R.string.action_send_code)
                },
            )
        }
    }
}

@Composable
private fun EmailForm(state: AuthUiState, vm: AuthViewModel) {
    val register = state.mode == AuthMode.EMAIL_REGISTER
    if (register) {
        OutlinedTextField(
            value = state.displayName,
            onValueChange = vm::setDisplayName,
            label = { Text(stringResource(R.string.field_display_name)) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
    }
    OutlinedTextField(
        value = state.email,
        onValueChange = vm::setEmail,
        label = { Text(stringResource(R.string.field_email)) },
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
        modifier = Modifier.fillMaxWidth(),
    )
    OutlinedTextField(
        value = state.password,
        onValueChange = vm::setPassword,
        label = { Text(stringResource(R.string.field_password)) },
        supportingText = { Text(stringResource(R.string.password_rule)) },
        singleLine = true,
        visualTransformation = PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
        modifier = Modifier.fillMaxWidth(),
    )
    TextButton(onClick = { vm.setMode(if (register) AuthMode.EMAIL_LOGIN else AuthMode.EMAIL_REGISTER) }) {
        Text(stringResource(if (register) R.string.auth_switch_login else R.string.auth_switch_register))
    }
}
