package com.ktw.circumvent.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.AvatarImages
import com.ktw.circumvent.data.SavedVoiceSettings
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.util.PhoneNumberNormalizer
import com.ktw.circumvent.util.RgbColor

@Composable
fun ProfileSetupScreen(appViewModel: AppViewModel) {
    val session by appViewModel.state.collectAsStateWithLifecycle()
    // Saved, because Android may close the app while the camera is open.
    var name by rememberSaveable { mutableStateOf("") }
    var color by rememberSaveable { mutableStateOf(AvatarPalette.colors.first()) }
    var photo by rememberSaveable { mutableStateOf<ByteArray?>(null) }
    var photoError by remember { mutableStateOf<String?>(null) }
    val preview = remember(photo) { photo?.let(AvatarImages::decode) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Spacer(Modifier.height(48.dp))
        AvatarCircle(name.ifBlank { "You" }, color, 84, localPhoto = preview)
        ProfilePhotoMenu(
            hasPhoto = photo != null,
            isBusy = session.isSavingProfile,
            onPicked = { photo = it; photoError = null },
            onRemove = { photo = null; photoError = null },
            onError = { photoError = it },
        )
        photoError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        Text("Set up your profile", style = MaterialTheme.typography.headlineSmall, modifier = Modifier.padding(top = 16.dp))
        Text("Your family will see this name in chats.", color = MaterialTheme.colorScheme.onSurfaceVariant)
        OutlinedTextField(
            value = name,
            onValueChange = { name = it },
            label = { Text("Display name") },
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 20.dp),
        )
        ProfileColorPicker(name = name.ifBlank { "You" }, selected = color, onSelect = { color = it })
        session.error?.let {
            Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 12.dp))
        }
        Button(
            onClick = { appViewModel.saveProfile(name, color, photo) },
            enabled = name.trim().isNotEmpty() && !session.isSavingProfile,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 16.dp),
        ) { Text(if (session.isSavingProfile) "Saving…" else "Continue") }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    session: SessionState,
    onSave: (String, String) -> Unit,
    onPhotoPicked: (ByteArray) -> Unit,
    onPhotoRemoved: () -> Unit,
    onPhotoError: (String) -> Unit,
    onSignOut: () -> Unit,
    onBack: () -> Unit,
) {
    var name by rememberSaveable { mutableStateOf(session.profile?.displayName.orEmpty()) }
    var color by rememberSaveable { mutableStateOf(session.profile?.avatarColor ?: AvatarPalette.colors.first()) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Settings") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            AvatarCircle(name.ifBlank { "You" }, color, 72, session.profile?.photoURL)
            ProfilePhotoMenu(
                hasPhoto = session.profile?.photoURL != null,
                isBusy = session.isUpdatingPhoto,
                onPicked = onPhotoPicked,
                onRemove = onPhotoRemoved,
                onError = onPhotoError,
            )
            OutlinedTextField(
                value = name,
                onValueChange = { name = it },
                label = { Text("Display name") },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 16.dp),
            )
            ProfileColorPicker(name = name.ifBlank { "You" }, selected = color, onSelect = { color = it })
            session.profile?.phoneNumber?.let {
                Text(
                    "Phone ${PhoneNumberNormalizer.prettyE164(it)}",
                    modifier = Modifier.padding(top = 12.dp),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Button(
                onClick = { onSave(name, color) },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 16.dp),
            ) { Text("Save profile") }
            VoiceSettingsSection()
            TextButton(onClick = onSignOut, modifier = Modifier.padding(top = 8.dp)) {
                Text("Sign out", color = MaterialTheme.colorScheme.error)
            }
            session.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        }
    }
}

@Composable
private fun VoiceSettingsSection() {
    val context = LocalContext.current
    val settings = remember { SavedVoiceSettings(context) }
    var isLiveMode by remember { mutableStateOf(settings.isLiveMode) }
    Column(Modifier.fillMaxWidth().padding(top = 24.dp)) {
        Text(
            "Voice Messages",
            style = MaterialTheme.typography.titleSmall,
            modifier = Modifier.semantics { heading() },
        )
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .toggleable(isLiveMode, role = Role.Switch) {
                    isLiveMode = it
                    settings.isLiveMode = it
                }
                .padding(vertical = 8.dp),
        ) {
            Text("Live Mode", modifier = Modifier.weight(1f))
            Switch(checked = isLiveMode, onCheckedChange = null)
        }
        Text(
            if (isLiveMode) {
                "Hold the mic button while you talk and let go to send. Slide left to cancel. " +
                    "New voice messages play as they arrive while you're viewing that chat."
            } else {
                "Tap the mic button to start recording, then tap Send. Turn on Live Mode to hold to record " +
                    "and play new voice messages automatically while you're viewing that chat."
            },
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/**
 * Someone's photo, or their initials in their color while there is none.
 * [localPhoto] is a photo that isn't uploaded yet.
 */
@Composable
fun AvatarCircle(
    name: String,
    colorHex: String,
    size: Int,
    photoURL: String? = null,
    localPhoto: ImageBitmap? = null,
) {
    val photo = localPhoto ?: rememberAvatarPhoto(photoURL)
    Box(
        modifier = Modifier
            .size(size.dp)
            .clip(CircleShape)
            .background(parseHex(colorHex)),
        contentAlignment = Alignment.Center,
    ) {
        if (photo != null) {
            Image(photo, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        } else {
            // Sized to the circle, whatever the phone's text size is.
            val fontSize = with(LocalDensity.current) { (size * 0.36f).dp.toSp() }
            Text(
                AvatarPalette.initials(name),
                color = if (AvatarPalette.usesDarkInitials(colorHex)) Color.Black else Color.White,
                fontSize = fontSize,
                lineHeight = fontSize,
                fontWeight = FontWeight.SemiBold,
            )
        }
    }
}

@Composable
private fun rememberAvatarPhoto(url: String?): ImageBitmap? {
    var photo by remember(url) { mutableStateOf(url?.let(AvatarImages::cached)) }
    LaunchedEffect(url) {
        if (url != null && photo == null) photo = AvatarImages.load(url)
    }
    return photo
}

fun parseHex(hex: String): Color {
    val rgb = RgbColor.parse(hex) ?: return Color(0xFF2E6150)
    return Color(rgb.red, rgb.green, rgb.blue)
}
