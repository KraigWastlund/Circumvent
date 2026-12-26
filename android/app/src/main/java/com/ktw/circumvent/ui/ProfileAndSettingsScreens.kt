package com.ktw.circumvent.ui

import android.widget.Toast
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.Cake
import androidx.compose.material.icons.outlined.Contrast
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.PrivacyTip
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.outlined.Science
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.AppAppearance
import com.ktw.circumvent.data.AppearanceSetting
import com.ktw.circumvent.data.AvatarImages
import com.ktw.circumvent.data.Labs
import com.ktw.circumvent.data.LabsChoice
import com.ktw.circumvent.data.LabsFlag
import com.ktw.circumvent.data.SavedVoiceSettings
import com.ktw.circumvent.diagnostics
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.PinnedChats
import com.ktw.circumvent.model.ProfileEdit
import com.ktw.circumvent.util.AccountDeletion
import com.ktw.circumvent.util.AppLinks
import com.ktw.circumvent.util.PhoneNumberNormalizer
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.ThreadNames

@Composable
fun ProfileSetupScreen(appViewModel: AppViewModel) {
    val session by appViewModel.state.collectAsStateWithLifecycle()
    // Saved, because Android may close the app while the camera is open.
    var name by rememberSaveable { mutableStateOf("") }
    var color by rememberSaveable { mutableStateOf(AvatarPalette.colors.first()) }
    var textColor by rememberSaveable { mutableStateOf<String?>(null) }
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
            label = { Text("Name") },
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 20.dp),
        )
        ProfileColorPicker(name = name.ifBlank { "You" }, selected = color, onSelect = { color = it })
        FontColorPicker(bubbleHex = color, selected = textColor, onSelect = { textColor = it })
        session.error?.let {
            Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 12.dp))
        }
        Button(
            onClick = { appViewModel.saveProfile(name, color, textColor, photo) },
            enabled = name.trim().isNotEmpty() && !session.isSavingProfile,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 16.dp),
        ) { Text(if (session.isSavingProfile) "Saving…" else "Continue") }
    }
}

/** [onSaveChanges] is called whenever this screen is left, with what was changed, if anything. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    session: SessionState,
    onSaveChanges: (ProfileEdit) -> Unit,
    onPhotoPicked: (ByteArray) -> Unit,
    onPhotoRemoved: () -> Unit,
    onPhotoError: (String) -> Unit,
    onSignOut: () -> Unit,
    onDeleteAccount: () -> Unit,
    onPinnedColumns: (Int) -> Unit,
    onMyBirthday: () -> Unit,
    onBlockedPeople: () -> Unit,
    onWhatsNew: () -> Unit,
    onBack: () -> Unit,
) {
    // Null until touched, so leaving never puts back something changed on another device.
    var editedName by rememberSaveable { mutableStateOf<String?>(null) }
    var editedColor by rememberSaveable { mutableStateOf<String?>(null) }
    // ProfileEdit.AUTO for a change back to Auto.
    var editedTextColor by rememberSaveable { mutableStateOf<String?>(null) }
    // Blank to remove it.
    var editedChatName by rememberSaveable { mutableStateOf<String?>(null) }
    val name = editedName ?: session.profile?.displayName.orEmpty()
    val chatName = editedChatName ?: session.profile?.chatDisplayName.orEmpty()
    val hasValidChatName = ProfileEdit(chatDisplayName = editedChatName).hasValidChatName
    val color = editedColor ?: session.profile?.avatarColor ?: AvatarPalette.colors.first()
    val textColor = ProfileEdit(bubbleTextColor = editedTextColor).textColorOver(session.profile?.bubbleTextColor)
    val hasValidName = ProfileEdit(displayName = editedName).hasValidName
    val activity = LocalActivity.current
    val context = LocalContext.current
    val labs = remember { Labs.of(context) }
    var showsLabs by remember { mutableStateOf(labs.isVisible) }

    // Back, a tapped notification, and leaving the app, which may never come back.
    LifecycleStartEffect(Unit) {
        onStopOrDispose {
            // Turning the phone isn't leaving: the edits carry over.
            if (activity?.isChangingConfigurations != true) {
                val edit = ProfileEdit(editedName, editedColor, editedTextColor, editedChatName)
                onSaveChanges(edit)
                if (edit.hasValidName) editedName = null
                if (edit.hasValidChatName) editedChatName = null
                editedColor = null
                editedTextColor = null
            }
        }
    }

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
                .consumeWindowInsets(padding)
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                AvatarCircle(name.ifBlank { "You" }, color, 72, session.profile?.photoURL)
                ProfilePhotoMenu(
                    hasPhoto = session.profile?.photoURL != null,
                    isBusy = session.isUpdatingPhoto,
                    onPicked = onPhotoPicked,
                    onRemove = onPhotoRemoved,
                    onError = onPhotoError,
                )
                session.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                OutlinedTextField(
                    value = name,
                    onValueChange = { editedName = it },
                    label = { Text("Name") },
                    isError = !hasValidName,
                    supportingText = if (hasValidName) {
                        null
                    } else {
                        { Text("${ProfileEdit.INVALID_NAME} Until then, your old name is kept.") }
                    },
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 16.dp),
                )
                OutlinedTextField(
                    value = chatName,
                    onValueChange = { editedChatName = it },
                    label = { Text("Display Name (optional)") },
                    isError = !hasValidChatName,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
                    supportingText = {
                        Text(
                            if (hasValidChatName) {
                                "People see your Display Name in chats. Leave it blank to use your regular name. " +
                                    "To change it for one chat, open the chat's info."
                            } else {
                                "${ThreadNames.TOO_LONG} Until then, your old Display Name is kept."
                            },
                        )
                    },
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 12.dp),
                )
                ProfileColorPicker(name = name.ifBlank { "You" }, selected = color, onSelect = { editedColor = it })
                FontColorPicker(
                    bubbleHex = color,
                    selected = textColor,
                    onSelect = { editedTextColor = it ?: ProfileEdit.AUTO },
                )
                session.profile?.phoneNumber?.let {
                    Text(
                        "Phone ${PhoneNumberNormalizer.prettyE164(it)}",
                        modifier = Modifier.padding(top = 12.dp),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            AppearanceRow()
            PinnedChatsRow(session.pins.columns, onPinnedColumns)
            VoiceSettingsSection()
            SettingsRow("My Birthday", Icons.Outlined.Cake, onClick = onMyBirthday)
            SettingsRow("Blocked People", Icons.Outlined.Block, onClick = onBlockedPeople)
            SettingsRow("What's New", Icons.Outlined.AutoAwesome, onClick = onWhatsNew)
            SettingsSection("Share") {
                ShareAppRow()
                MoreAppsRow()
            }
            SettingsSection("Support") {
                SupportRow()
                SendFeedbackRow()
                SettingsLinkRow("Privacy Policy", Icons.Outlined.PrivacyTip, AppLinks.PRIVACY_POLICY_URL)
                SettingsLinkRow("Terms of Use", Icons.Outlined.Description, AppLinks.TERMS_OF_USE_URL)
            }
            SettingsSection("Diagnostics") { CrashReportsRow() }
            if (showsLabs) LabsSection(labs)
            SettingsSection("Account") {
                ConfirmedRow(
                    label = if (session.isSigningOut) "Signing out…" else "Sign out",
                    question = "Sign out of Yak Yak?",
                    detail = "You can sign back in with your phone number.",
                    action = "Sign out",
                    enabled = !session.isSigningOut,
                    onConfirm = onSignOut,
                )
                ConfirmedRow(
                    label = "Delete Account",
                    question = "Delete your account?",
                    detail = AccountDeletion.WARNING,
                    action = "Delete Account",
                    enabled = !session.isSigningOut,
                    onConfirm = onDeleteAccount,
                )
            }
            VersionRow(isUnlocked = showsLabs) {
                labs.unlock()
                showsLabs = true
                Toast.makeText(context, "Labs is now in Settings, above Account.", Toast.LENGTH_LONG).show()
            }
        }
    }
}

/** A titled group of rows, with an optional explanation below them. */
@Composable
internal fun SettingsSection(title: String, footer: String? = null, rows: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth()) {
        Text(
            title,
            style = MaterialTheme.typography.titleSmall,
            modifier = Modifier.semantics { heading() },
        )
        rows()
        if (footer != null) {
            Text(
                footer,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun AppearanceRow() {
    val context = LocalContext.current
    val activity = LocalActivity.current
    val setting = remember { AppearanceSetting(context.applicationContext) }
    var appearance by remember { mutableStateOf(setting.current) }
    var isOpen by rememberSaveable { mutableStateOf(false) }
    SettingsRow("Appearance", Icons.Outlined.Contrast, subtitle = appearance.title) { isOpen = true }
    if (isOpen) {
        ChoiceDialog(
            title = "Appearance",
            choices = AppAppearance.entries,
            selection = appearance,
            titleOf = { it.title },
            onSelect = {
                isOpen = false
                appearance = it
                setting.change(it, activity)
            },
            onDismiss = { isOpen = false },
        )
    }
}

/** How many pinned chats go side by side above the chat list. */
@Composable
private fun PinnedChatsRow(columns: Int, onSelect: (Int) -> Unit) {
    var isOpen by rememberSaveable { mutableStateOf(false) }
    SettingsRow("Pinned Chats", Icons.Outlined.PushPin, subtitle = "$columns across") { isOpen = true }
    if (isOpen) {
        ChoiceDialog(
            title = "Pinned Chats",
            choices = PinnedChats.COLUMN_CHOICES,
            selection = columns,
            titleOf = { "$it across" },
            onSelect = {
                isOpen = false
                if (it != columns) onSelect(it)
            },
            onDismiss = { isOpen = false },
        )
    }
}

/** Asks for one of [choices]. */
@Composable
internal fun <T> ChoiceDialog(
    title: String,
    choices: List<T>,
    selection: T,
    titleOf: (T) -> String,
    detailOf: (T) -> String? = { null },
    onSelect: (T) -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()).selectableGroup()) {
                choices.forEach { choice ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .selectable(choice == selection, role = Role.RadioButton) { onSelect(choice) }
                            .heightIn(min = 48.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        RadioButton(selected = choice == selection, onClick = null)
                        SettingsRowText(titleOf(choice), detailOf(choice))
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

/** Experiments: a row for each of [Labs.flags]. */
@Composable
private fun LabsSection(labs: Labs) {
    SettingsSection("Labs", footer = "Things we're trying out. They may change or go away.") {
        Labs.flags.forEach { LabsRow(labs, it) }
    }
}

@Composable
private fun <T : LabsChoice> LabsRow(labs: Labs, flag: LabsFlag<T>) {
    var selection by remember { mutableStateOf(labs[flag]) }
    var isOpen by rememberSaveable { mutableStateOf(false) }
    SettingsRow(flag.title, Icons.Outlined.Science, subtitle = selection.title) { isOpen = true }
    if (isOpen) {
        ChoiceDialog(
            title = flag.title,
            choices = flag.choices,
            selection = selection,
            titleOf = { it.title },
            detailOf = { it.detail },
            onSelect = {
                isOpen = false
                selection = it
                labs[flag] = it
            },
            onDismiss = { isOpen = false },
        )
    }
}

/** Tapping it often enough calls [onUnlock]. */
@Composable
private fun VersionRow(isUnlocked: Boolean, onUnlock: () -> Unit) {
    var taps by remember { mutableIntStateOf(0) }
    Text(
        "Yak Yak $APP_VERSION",
        modifier = Modifier
            .fillMaxWidth()
            // Nothing shows that it can be tapped.
            .clickable(interactionSource = null, indication = null, enabled = !isUnlocked) {
                taps++
                if (taps >= Labs.TAPS_TO_UNLOCK) onUnlock()
            }
            .heightIn(min = 48.dp)
            .wrapContentHeight(),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        textAlign = TextAlign.Center,
    )
}

@Composable
private fun VoiceSettingsSection() {
    val context = LocalContext.current
    val settings = remember { SavedVoiceSettings(context) }
    var isLiveMode by remember { mutableStateOf(settings.isLiveMode) }
    SettingsSection(
        title = "Voice Messages",
        footer = if (isLiveMode) {
            "Hold the mic or video button to record and let go to send. Slide left to cancel. " +
                "New voice messages play as they arrive while you're viewing that chat."
        } else {
            "Tap the mic or video button to start recording, then tap Send. Turn on Live Mode to hold to record " +
                "and play new voice messages automatically while you're viewing that chat."
        },
    ) {
        SettingsSwitchRow("Live Mode", isLiveMode) {
            isLiveMode = it
            settings.isLiveMode = it
        }
    }
}

@Composable
private fun CrashReportsRow() {
    val diagnostics = LocalContext.current.diagnostics
    var isOn by remember { mutableStateOf(diagnostics.crashReportsEnabled) }
    SettingsSwitchRow(
        "Crash Reports",
        isOn,
        icon = Icons.Outlined.WarningAmber,
        subtitle = "Send anonymous crash and diagnostic data to help fix bugs.",
    ) {
        isOn = it
        diagnostics.crashReportsEnabled = it
    }
}

@Composable
internal fun SettingsSwitchRow(
    title: String,
    isOn: Boolean,
    icon: ImageVector? = null,
    subtitle: String? = null,
    enabled: Boolean = true,
    onChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .toggleable(isOn, enabled = enabled, role = Role.Switch, onValueChange = onChange)
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        if (icon != null) Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        SettingsRowText(title, subtitle, Modifier.weight(1f))
        Switch(checked = isOn, onCheckedChange = null, enabled = enabled)
    }
}

/** With [isEditable], an orange icon and a chevron show that the row's own value can be changed. */
@Composable
fun SettingsRow(
    title: String,
    icon: ImageVector,
    subtitle: String? = null,
    isEditable: Boolean = false,
    onClick: () -> Unit,
) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = 48.dp)
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Icon(icon, contentDescription = null, tint = if (isEditable) MaterialTheme.colorScheme.primary else muted)
        SettingsRowText(title, subtitle, Modifier.weight(1f))
        if (isEditable) {
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = muted)
        }
    }
}

@Composable
private fun SettingsRowText(title: String, subtitle: String?, modifier: Modifier = Modifier) {
    Column(modifier) {
        Text(title, style = MaterialTheme.typography.bodyLarge)
        if (subtitle != null) {
            Text(
                subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun SettingsLinkRow(title: String, icon: ImageVector, url: String) {
    val context = LocalContext.current
    SettingsRow(title, icon) { openWebLink(context, url) }
}

/** A red row that asks before it does [onConfirm]. */
@Composable
internal fun ConfirmedRow(
    label: String,
    question: String,
    detail: String,
    action: String,
    enabled: Boolean,
    onConfirm: () -> Unit,
) {
    var confirm by rememberSaveable { mutableStateOf(false) }
    Text(
        label,
        color = MaterialTheme.colorScheme.error,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, role = Role.Button) { confirm = true }
            .padding(vertical = 14.dp),
    )
    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(question) },
            text = { Text(detail) },
            confirmButton = {
                TextButton(onClick = {
                    confirm = false
                    onConfirm()
                }) {
                    Text(action, color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirm = false }) { Text("Cancel") }
            },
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
