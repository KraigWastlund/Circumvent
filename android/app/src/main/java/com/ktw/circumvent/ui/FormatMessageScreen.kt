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
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.util.MessageEditing
import com.ktw.circumvent.util.MessageMentions
import kotlinx.coroutines.flow.drop

/**
 * "Format Text" in the + menu opens this: the draft in a larger editor with formatting tools.
 * Closing it any way other than Send gives the draft back.
 */
@Composable
internal fun FormatMessageScreen(
    editor: FormattedTextEditor,
    /** Knows who can be mentioned. */
    draft: ComposerDraft,
    /** Gets the words, for "is typing". */
    onTextChanged: (String) -> Unit,
    onSend: () -> Unit,
    onClose: () -> Unit,
) {
    val currentOnTextChanged by rememberUpdatedState(onTextChanged)
    LaunchedEffect(editor) {
        snapshotFlow { editor.text.text }.drop(1).collect { currentOnTextChanged(it) }
    }
    BackHandler(onBack = onClose)

    FormattedEditorScreen(
        title = "Format Message",
        editor = editor,
        closeButton = {
            IconButton(onClick = onClose) { Icon(Icons.Filled.Close, contentDescription = "Close and keep draft") }
        },
        doneButton = {
            val text = editor.text
            TextButton(onClick = onSend, enabled = text.text.isNotBlank() && MessageEditing.limitText(text) == null) {
                Text("Send")
            }
        },
        aboveTools = {
            val help = remember(editor.text, editor.selectionStart, editor.selectionEnd, draft.mentionPeople, draft.plainNames) {
                if (editor.selectionStart != editor.selectionEnd) return@remember null
                MessageMentions.help(editor.text.text, editor.selectionEnd, draft.mentionPeople, draft.plainNames)
            }
            help?.let {
                MentionStrip(
                    it,
                    onPick = { person -> editor.insertMention(it, person) },
                    onKeepPlain = { detected -> draft.plainNames += detected.uids },
                )
            }
        },
    )
}

/** The large editor with the formatting tools under it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FormattedEditorScreen(
    title: String,
    editor: FormattedTextEditor,
    closeButton: @Composable () -> Unit,
    doneButton: @Composable () -> Unit,
    /** Shown unless the text has a problem of its own. */
    errorText: String? = null,
    /** Between the words and the tools. */
    aboveTools: @Composable () -> Unit = {},
) {
    Scaffold(
        topBar = {
            TopAppBar(title = { Text(title) }, navigationIcon = closeButton, actions = { doneButton() })
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .imePadding(),
        ) {
            val text = editor.text
            (remember(text) { MessageEditing.limitText(text) } ?: errorText)?.let {
                Text(
                    it,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier
                        .padding(horizontal = 16.dp, vertical = 4.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
            FormattedTextField(editor, Modifier.weight(1f).fillMaxWidth())
            aboveTools()
            HorizontalDivider()
            FormattingToolbar(editor)
        }
    }
}
