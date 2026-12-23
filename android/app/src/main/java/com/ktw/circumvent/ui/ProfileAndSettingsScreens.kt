package com.ktw.circumvent.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.AvatarImages
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.util.PhoneNumberNormalizer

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
        ColorPicker(selected = color, onSelect = { color = it })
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
            ColorPicker(selected = color, onSelect = { color = it })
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
            TextButton(onClick = onSignOut, modifier = Modifier.padding(top = 8.dp)) {
                Text("Sign out", color = MaterialTheme.colorScheme.error)
            }
            session.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        }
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
                color = Color.White,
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

@Composable
fun ColorPicker(selected: String, onSelect: (String) -> Unit) {
    Row(
        modifier = Modifier.padding(top = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        AvatarPalette.colors.forEach { hex ->
            Box(
                modifier = Modifier
                    .size(28.dp)
                    .clip(CircleShape)
                    .background(parseHex(hex))
                    .then(if (hex == selected) Modifier.border(2.dp, MaterialTheme.colorScheme.onSurface, CircleShape) else Modifier)
                    .clickable { onSelect(hex) },
            )
        }
    }
}

fun parseHex(hex: String): Color {
    val cleaned = hex.removePrefix("#")
    val value = cleaned.toLongOrNull(16) ?: return Color(0xFF2E6150)
    return Color(0xFF000000 or value)
}
