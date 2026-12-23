package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.notYetIn

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatInfoScreen(
    chat: Chat,
    session: SessionState,
    info: ChatInfoState,
    invites: List<GroupInvite>,
    onNameChanged: (String) -> Unit,
    onPhoneChanged: (String) -> Unit,
    onInvite: () -> Unit,
    onLeave: () -> Unit,
    onMuteChanged: (Boolean) -> Unit,
    onBack: () -> Unit,
) {
    // The phone's Back button closes this screen, not the whole chat.
    BackHandler(onBack = onBack)
    val openInvites = invites.notYetIn(chat)
    var confirmLeave by rememberSaveable { mutableStateOf(false) }

    if (confirmLeave) {
        AlertDialog(
            onDismissRequest = { confirmLeave = false },
            title = { Text("Leave this group?") },
            text = { Text("You won't see this chat or get its messages unless someone invites you back.") },
            confirmButton = {
                TextButton(onClick = {
                    confirmLeave = false
                    onLeave()
                }) {
                    Text("Leave", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmLeave = false }) { Text("Cancel") }
            },
        )
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (chat.isGroup) "Group info" else "Chat info") },
                navigationIcon = {
                    IconButton(onClick = onBack, enabled = !info.isLeaving) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    if (info.name.isSaving) {
                        CircularProgressIndicator(Modifier.padding(end = 16.dp).size(24.dp), strokeWidth = 2.dp)
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
        ) {
            // Above the list, so it can be seen wherever the list is scrolled.
            info.error?.let {
                Text(
                    it,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier
                        .padding(start = 16.dp, end = 16.dp, top = 8.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
            LazyColumn(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .padding(16.dp),
            ) {
                if (chat.isGroup) {
                    item {
                        OutlinedTextField(
                            value = info.name.text,
                            onValueChange = onNameChanged,
                            label = { Text("Group name (optional)") },
                            enabled = !info.name.isSaving,
                            singleLine = true,
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(bottom = 16.dp),
                        )
                    }
                }
                item {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(bottom = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("Mute notifications", modifier = Modifier.weight(1f))
                        Switch(
                            checked = chat.isMutedBy(session.uid.orEmpty()),
                            onCheckedChange = onMuteChanged,
                        )
                    }
                }
                item { Text("Members", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(bottom = 8.dp)) }
                items(chat.memberIds) { uid -> PersonRow(session.profileFor(uid)) }
                if (openInvites.isNotEmpty()) {
                    item {
                        Column(Modifier.padding(top = 16.dp, bottom = 8.dp)) {
                            Text("Invited", style = MaterialTheme.typography.titleMedium)
                            Text(
                                "They can't see this chat until they accept.",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    items(openInvites) { PersonRow(session.profileFor(it.uid)) }
                }
                if (chat.isGroup) {
                    item {
                        OutlinedTextField(
                            value = info.phone,
                            onValueChange = onPhoneChanged,
                            enabled = !info.isInviting,
                            label = { Text("Invite by phone number") },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 12.dp),
                        )
                        info.inviteStatus?.let {
                            Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp))
                        }
                        Button(onClick = onInvite, enabled = !info.isInviting, modifier = Modifier.padding(top = 8.dp)) {
                            Text("Invite")
                        }
                        TextButton(
                            onClick = { confirmLeave = true },
                            enabled = !info.isLeaving && !info.name.isSaving,
                            modifier = Modifier.padding(top = 16.dp),
                        ) {
                            Text(
                                if (info.isLeaving) "Leaving…" else "Leave group",
                                color = MaterialTheme.colorScheme.error,
                            )
                            if (info.isLeaving) {
                                CircularProgressIndicator(Modifier.padding(start = 8.dp).size(16.dp), strokeWidth = 2.dp)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PersonRow(profile: PublicProfile?) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        AvatarCircle(profile?.displayName ?: "Member", profile?.avatarColor ?: AvatarPalette.colors.first(), 36, profile?.photoURL)
        Text(profile?.displayName ?: "Family member", modifier = Modifier.padding(start = 12.dp))
    }
}
