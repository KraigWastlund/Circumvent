package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.util.ReportDraft
import com.ktw.circumvent.util.ReportReason

/** Sends a report about a person or one of their messages. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ReportScreen(
    report: ReportDraft,
    onReason: (ReportReason) -> Unit,
    onNote: (String) -> Unit,
    onSend: () -> Unit,
    onClose: () -> Unit,
) {
    val name = report.target.name
    val isMessage = report.target.messageId != null
    BackHandler { if (!report.isSending) onClose() }

    if (report.isSent) {
        AlertDialog(
            onDismissRequest = onClose,
            title = { Text("Report sent") },
            text = { Text("Thank you. We'll look at it. You can also block $name from the chat's Info screen.") },
            confirmButton = { TextButton(onClick = onClose) { Text("OK") } },
        )
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Text(
                        if (isMessage) "Report message" else "Report $name",
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                },
                navigationIcon = {
                    IconButton(onClick = onClose, enabled = !report.isSending) {
                        Icon(Icons.Filled.Close, contentDescription = "Cancel")
                    }
                },
                actions = {
                    if (report.isSending) {
                        CircularProgressIndicator(Modifier.padding(end = 16.dp).size(24.dp), strokeWidth = 2.dp)
                    } else {
                        TextButton(onClick = onSend, enabled = report.canSend) { Text("Send") }
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
        ) {
            report.error?.let {
                Text(
                    it,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier
                        .padding(bottom = 12.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
            Text(
                "Why are you reporting this?",
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.semantics { heading() },
            )
            Column(Modifier.selectableGroup()) {
                ReportReason.entries.forEach { reason ->
                    val selected = report.reason == reason
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .selectable(
                                selected,
                                enabled = !report.isSending,
                                role = Role.RadioButton,
                                onClick = { onReason(reason) },
                            )
                            .heightIn(min = 48.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        RadioButton(selected, onClick = null)
                        Text(reason.title, style = MaterialTheme.typography.bodyLarge)
                    }
                }
            }
            OutlinedTextField(
                value = report.note,
                onValueChange = onNote,
                label = { Text("Details (optional)") },
                enabled = !report.isSending,
                minLines = 3,
                maxLines = 8,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 12.dp),
            )
            val sent = if (isMessage) "This message, your name, and" else "Your name and"
            Text(
                "$sent $name's name and phone number are sent to the Yak Yak team. $name isn't told.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = 8.dp),
            )
        }
    }
}

/** Asks before blocking someone, and explains what it does. */
@Composable
internal fun BlockDialog(name: String, onBlock: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Block $name?") },
        text = {
            Text(
                "They can't message you one-on-one or invite you to a group. " +
                    "You'll still see each other in groups you share. They aren't told.",
            )
        },
        confirmButton = {
            TextButton(onClick = onBlock) { Text("Block", color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

@Composable
internal fun RemoveMemberDialog(name: String, onRemove: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Remove $name from the group?") },
        text = { Text("They will no longer see this chat or its messages.") },
        confirmButton = {
            TextButton(onClick = onRemove) { Text("Remove", color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

/** Takes the place of the message box in a one-to-one chat with someone you blocked. */
@Composable
internal fun BlockedChatBar(name: String, isWorking: Boolean, onUnblock: () -> Unit) {
    Surface(color = MaterialTheme.colorScheme.surfaceVariant, modifier = Modifier.fillMaxWidth()) {
        Column(
            Modifier.padding(12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                "You blocked $name. Neither of you can send messages here.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            )
            OutlinedButton(onClick = onUnblock, enabled = !isWorking) { Text("Unblock") }
        }
    }
}

/** Settings > Blocked People. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BlockedPeopleScreen(session: SessionState, onUnblock: (String) -> Unit, onBack: () -> Unit) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Blocked People") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        if (session.blockedUids.isEmpty()) {
            Box(Modifier.fillMaxSize().padding(padding).padding(32.dp), contentAlignment = Alignment.Center) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text("No one is blocked", style = MaterialTheme.typography.titleMedium)
                    Text(
                        "To block someone, open a chat with them, tap the info button, then tap the button " +
                            "next to their name.",
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            }
            return@Scaffold
        }
        LazyColumn(Modifier.fillMaxSize().padding(padding), contentPadding = PaddingValues(16.dp)) {
            items(session.blockedUids, key = { it }) { uid ->
                val profile = session.profileFor(uid)
                val name = profile?.displayName
                Row(
                    Modifier.fillMaxWidth().padding(vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    AvatarCircle(
                        name ?: "Member",
                        profile?.avatarColor ?: AvatarPalette.colors.first(),
                        36,
                        profile?.photoURL,
                    )
                    Text(
                        name ?: "Unknown person",
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (session.changingBlockUid == uid) {
                        CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                    } else {
                        OutlinedButton(
                            onClick = { onUnblock(uid) },
                            enabled = session.changingBlockUid == null,
                            modifier = Modifier.semantics { contentDescription = "Unblock ${name ?: "this person"}" },
                        ) {
                            Text("Unblock")
                        }
                    }
                }
            }
        }
    }
}
