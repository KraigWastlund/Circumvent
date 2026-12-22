package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.util.PhoneNumberNormalizer

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatInfoScreen(
    chat: Chat,
    session: SessionState,
    onRename: (String) -> Unit,
    onAddMember: (String) -> Unit,
    onLeave: () -> Unit,
    onMuteChanged: (Boolean) -> Unit,
    onBack: () -> Unit,
) {
    var title by remember { mutableStateOf(chat.title.orEmpty()) }
    var phone by remember { mutableStateOf("") }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (chat.isGroup) "Group info" else "Chat info") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(16.dp),
        ) {
            if (chat.isGroup) {
                item {
                    OutlinedTextField(
                        value = title,
                        onValueChange = { title = it },
                        label = { Text("Group name") },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Button(onClick = { onRename(title) }, modifier = Modifier.padding(top = 8.dp, bottom = 16.dp)) {
                        Text("Save name")
                    }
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
            items(chat.memberIds) { uid ->
                val profile = session.publicProfiles[uid]
                Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    AvatarCircle(profile?.displayName ?: "Member", profile?.avatarColor ?: AvatarPalette.colors.first(), 36)
                    Column(Modifier.padding(start = 12.dp)) {
                        Text(profile?.displayName ?: "Family member")
                        chat.memberPhones[uid]?.let {
                            Text(PhoneNumberNormalizer.prettyE164(it), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
            if (chat.isGroup) {
                item {
                    OutlinedTextField(
                        value = phone,
                        onValueChange = { phone = it },
                        label = { Text("Add member by phone") },
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(top = 12.dp),
                    )
                    Button(onClick = { onAddMember(phone); phone = "" }, modifier = Modifier.padding(top = 8.dp)) {
                        Text("Add member")
                    }
                    TextButton(onClick = onLeave, modifier = Modifier.padding(top = 16.dp)) {
                        Text("Leave group", color = MaterialTheme.colorScheme.error)
                    }
                }
            }
        }
    }
}
