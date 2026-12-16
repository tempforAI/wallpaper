package com.tempforai.wallpaper.ui.profile

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import coil.compose.AsyncImage
import com.tempforai.wallpaper.AppContainer
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.data.model.AssetRole
import com.tempforai.wallpaper.data.model.UpdateMeRequest
import com.tempforai.wallpaper.data.upload.ByteArrayProgressBody
import com.tempforai.wallpaper.ui.AppNavigator
import com.tempforai.wallpaper.ui.common.BaseViewModel
import com.tempforai.wallpaper.ui.common.CollectMessages
import com.tempforai.wallpaper.ui.common.UiText
import com.tempforai.wallpaper.ui.common.containerViewModel
import com.tempforai.wallpaper.ui.components.BackButton
import com.tempforai.wallpaper.ui.components.UserAvatar
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import okhttp3.MediaType.Companion.toMediaType

data class EditProfileState(
    val displayName: String = "",
    val bio: String = "",
    val avatarUrl: String? = null,
    /** Newly picked avatar, JPEG bytes ready for upload. */
    val newAvatar: ByteArray? = null,
    val saving: Boolean = false,
    val saved: Boolean = false,
) {
    override fun equals(other: Any?): Boolean =
        other is EditProfileState && other.displayName == displayName && other.bio == bio &&
            other.avatarUrl == avatarUrl && other.newAvatar === newAvatar && other.saving == saving && other.saved == saved

    override fun hashCode(): Int = displayName.hashCode() * 31 + bio.hashCode()
}

class EditProfileViewModel(private val container: AppContainer) : BaseViewModel() {

    private val _state = MutableStateFlow(
        container.session.me.value.let { me ->
            EditProfileState(displayName = me?.displayName.orEmpty(), bio = me?.bio.orEmpty(), avatarUrl = me?.avatarUrl)
        },
    )
    val state: StateFlow<EditProfileState> = _state.asStateFlow()

    fun setName(value: String) = _state.update { it.copy(displayName = value.take(MAX_NAME)) }
    fun setBio(value: String) = _state.update { it.copy(bio = value.take(MAX_BIO)) }

    fun pickAvatar(uri: Uri) {
        viewModelScope.launch {
            try {
                val bytes = container.mediaInspector.avatarJpeg(uri)
                _state.update { it.copy(newAvatar = bytes) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                showMessage(UiText.Res(R.string.err_unsupported_media))
            }
        }
    }

    fun save() {
        val s = _state.value
        if (s.saving) return
        val name = s.displayName.trim()
        if (name.isEmpty()) {
            showMessage(UiText.Res(R.string.err_name_required))
            return
        }
        _state.update { it.copy(saving = true) }
        viewModelScope.launch {
            try {
                val repo = container.repository
                var avatarKey: String? = null
                val avatar = s.newAvatar
                if (avatar != null) {
                    val ticket = repo.createUpload("avatar.jpg", JPEG, avatar.size.toLong(), AssetRole.AVATAR)
                    val type = (ticket.headers["Content-Type"] ?: JPEG).toMediaType()
                    repo.upload(ticket, ByteArrayProgressBody(avatar, type))
                    avatarKey = ticket.key
                }
                val me = repo.updateMe(UpdateMeRequest(displayName = name, bio = s.bio.trim(), avatarKey = avatarKey))
                container.session.updateMe(me)
                showMessage(UiText.Res(R.string.msg_profile_saved))
                _state.update { it.copy(saving = false, saved = true, avatarUrl = me.avatarUrl, newAvatar = null) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(saving = false) }
                showError(e)
            }
        }
    }

    private companion object {
        const val JPEG = "image/jpeg"
        const val MAX_NAME = 32
        const val MAX_BIO = 200
    }
}

@Composable
fun EditProfileScreen(nav: AppNavigator) {
    val vm = containerViewModel(key = "edit-profile") { c -> EditProfileViewModel(c) }
    val state by vm.state.collectAsStateWithLifecycle()
    CollectMessages(vm.messages)
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) vm.pickAvatar(uri)
    }
    LaunchedEffect(state.saved) { if (state.saved) nav.back() }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.edit_profile_title)) },
                navigationIcon = { BackButton(nav::back) },
                actions = {
                    TextButton(onClick = vm::save, enabled = !state.saving) { Text(stringResource(R.string.action_save)) }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .padding(padding)
                .fillMaxSize()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            val pickAvatar = {
                picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            }
            Box(
                modifier = Modifier
                    .size(96.dp)
                    .clip(CircleShape)
                    .clickable(onClick = pickAvatar),
                contentAlignment = Alignment.Center,
            ) {
                val newAvatar = state.newAvatar
                if (newAvatar != null) {
                    AsyncImage(
                        model = newAvatar,
                        contentDescription = stringResource(R.string.cd_avatar, state.displayName),
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    UserAvatar(url = state.avatarUrl, name = state.displayName, size = 96.dp)
                }
            }
            TextButton(onClick = pickAvatar) { Text(stringResource(R.string.action_change_avatar)) }
            OutlinedTextField(
                value = state.displayName,
                onValueChange = vm::setName,
                label = { Text(stringResource(R.string.field_display_name)) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
            OutlinedTextField(
                value = state.bio,
                onValueChange = vm::setBio,
                label = { Text(stringResource(R.string.field_bio)) },
                minLines = 3,
                maxLines = 6,
                modifier = Modifier.fillMaxWidth(),
            )
            if (state.saving) {
                CircularProgressIndicator()
            } else {
                Button(onClick = vm::save, modifier = Modifier.fillMaxWidth()) { Text(stringResource(R.string.action_save)) }
            }
            Text(
                stringResource(R.string.edit_profile_note),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}
