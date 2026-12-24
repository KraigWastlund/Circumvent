package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.ktw.circumvent.util.MessageEditing

/**
 * "Edit" from the long-press menu on your own text message, with the same formatting tools as
 * [FormatMessageScreen]. A screen of its own, so a half-typed new message stays untouched in the
 * message box.
 */
@Composable
internal fun EditMessageScreen(draft: MessageEditDraft, onSave: () -> Unit, onCancel: () -> Unit) {
    val text = draft.editor.text
    var askToDiscard by remember { mutableStateOf(false) }

    // A stray Back shouldn't throw away changes.
    BackHandler {
        if (MessageEditing.isChanged(text, draft.message, draft.editor.effect)) askToDiscard = true else onCancel()
    }

    FormattedEditorScreen(
        title = "Edit Message",
        editor = draft.editor,
        errorText = draft.errorText,
        closeButton = {
            IconButton(onClick = onCancel) { Icon(Icons.Filled.Close, contentDescription = "Cancel") }
        },
        doneButton = {
            TextButton(onClick = onSave, enabled = MessageEditing.canSave(text, draft.message, draft.editor.effect)) {
                Text("Save")
            }
        },
    )

    if (askToDiscard) {
        AlertDialog(
            onDismissRequest = { askToDiscard = false },
            title = { Text("Discard changes?") },
            confirmButton = { TextButton(onClick = onCancel) { Text("Discard") } },
            dismissButton = { TextButton(onClick = { askToDiscard = false }) { Text("Keep Editing") } },
        )
    }
}
