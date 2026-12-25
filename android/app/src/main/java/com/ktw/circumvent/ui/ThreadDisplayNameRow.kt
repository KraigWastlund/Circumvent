package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Badge
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.util.ThreadNames

/** What the user is called in this chat, and where that name comes from. Tap to change it. */
@Composable
internal fun ThreadDisplayNameRow(chat: Chat, me: PublicProfile, onChanged: (String) -> Unit) {
    var isOpen by rememberSaveable { mutableStateOf(false) }
    val current = ThreadNames.resolve(chat, me)
    val source = when (current.source) {
        ThreadNames.Source.CHAT -> "only in this chat"
        ThreadNames.Source.PROFILE -> "your Display Name from Settings"
        ThreadNames.Source.NAME -> "your regular name"
    }
    SettingsRow("Your Display Name", Icons.Outlined.Badge, subtitle = "${current.name} ($source)") { isOpen = true }
    if (isOpen) {
        ThreadDisplayNameDialog(
            // Not "current": saving that would fix a name that should follow the profile.
            initial = ThreadNames.known(chat.memberDisplayNames[me.uid]).orEmpty(),
            fallback = ThreadNames.withoutChat(me).name,
            onSave = {
                isOpen = false
                onChanged(it)
            },
            onDismiss = { isOpen = false },
        )
    }
}

@Composable
private fun ThreadDisplayNameDialog(
    initial: String,
    fallback: String,
    onSave: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var text by rememberSaveable { mutableStateOf(initial) }
    val isValid = ThreadNames.isValid(text)
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Your Display Name") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Text("Everyone in this chat sees this name for you. Your other chats don't change.")
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    label = { Text("Display Name (optional)") },
                    isError = !isValid,
                    singleLine = true,
                    supportingText = {
                        Text(if (isValid) "Leave it blank to use $fallback." else ThreadNames.TOO_LONG)
                    },
                    keyboardOptions = KeyboardOptions(
                        capitalization = KeyboardCapitalization.Words,
                        imeAction = ImeAction.Done,
                    ),
                    keyboardActions = KeyboardActions(onDone = { if (isValid) onSave(text) }),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 16.dp),
                )
            }
        },
        confirmButton = { TextButton(onClick = { onSave(text) }, enabled = isValid) { Text("Save") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
