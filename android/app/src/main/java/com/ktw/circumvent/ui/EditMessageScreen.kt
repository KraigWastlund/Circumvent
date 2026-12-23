package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.AlertDialog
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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.util.MessageEditDraft
import com.ktw.circumvent.util.MessageEditing

/**
 * "Edit" from the long-press menu on your own text message. A screen of its own, so a half-typed
 * new message stays untouched in the message box.
 *
 * @param onTextChanged Called for every change, so the formatting can follow the words.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun EditMessageScreen(
    draft: MessageEditDraft,
    onTextChanged: (String) -> Unit,
    onSave: () -> Unit,
    onCancel: () -> Unit,
) {
    var field by remember {
        mutableStateOf(TextFieldValue(draft.text.text, TextRange(draft.text.text.length)))
    }
    var askToDiscard by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }

    // A stray Back shouldn't throw away changes.
    BackHandler {
        if (MessageEditing.isChanged(field.text, draft.message)) askToDiscard = true else onCancel()
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Edit Message") },
                navigationIcon = {
                    IconButton(onClick = onCancel) { Icon(Icons.Filled.Close, contentDescription = "Cancel") }
                },
                actions = {
                    TextButton(onClick = onSave, enabled = MessageEditing.canSave(field.text, draft.message)) {
                        Text("Save")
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
                .padding(horizontal = 16.dp, vertical = 8.dp),
        ) {
            val note = if (MessageEditing.isTooLong(field.text)) {
                "Messages can be up to %,d characters.".format(MessageEditing.MAX_LENGTH)
            } else {
                draft.errorText
            }
            note?.let {
                Text(
                    it,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier
                        .padding(bottom = 8.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
            OutlinedTextField(
                value = field,
                onValueChange = {
                    field = it
                    onTextChanged(it.text)
                },
                modifier = Modifier
                    .weight(1f, fill = false)
                    .fillMaxWidth()
                    .focusRequester(focus),
                label = { Text("Message") },
            )
        }
    }

    if (askToDiscard) {
        AlertDialog(
            onDismissRequest = { askToDiscard = false },
            title = { Text("Discard changes?") },
            confirmButton = { TextButton(onClick = onCancel) { Text("Discard") } },
            dismissButton = { TextButton(onClick = { askToDiscard = false }) { Text("Keep Editing") } },
        )
    }
}
