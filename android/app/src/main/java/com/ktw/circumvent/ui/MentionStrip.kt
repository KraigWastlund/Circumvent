package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.util.DetectedMention
import com.ktw.circumvent.util.MentionCandidate
import com.ktw.circumvent.util.MentionHelp

/** The [MentionStrip] of the message box. By itself, so typing doesn't redraw the whole chat. */
@Composable
internal fun DraftMentionStrip(draft: ComposerDraft, modifier: Modifier = Modifier) {
    val help = draft.mentionHelp ?: return
    MentionStrip(
        help,
        onPick = { draft.insertMention(help, it) },
        onKeepPlain = { draft.plainNames += it.uids },
        modifier = modifier,
    )
}

/** Group members to mention, above the message box while a name is being typed. */
@Composable
internal fun MentionStrip(
    help: MentionHelp,
    onPick: (MentionCandidate) -> Unit,
    onKeepPlain: (DetectedMention) -> Unit,
    modifier: Modifier = Modifier,
) = LazyRow(
    modifier.fillMaxWidth(),
    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp),
    horizontalArrangement = Arrangement.spacedBy(8.dp),
) {
    help.detected?.let { detected ->
        item(key = "plain") {
            MentionChip("Don't mention ${detected.written}", onClick = { onKeepPlain(detected) }) {
                Text("Don't mention “${detected.written}”", maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
    items(help.people, key = { "person/${it.uid}" }) { person ->
        MentionChip("Mention ${person.name}", onClick = { onPick(person) }) {
            AvatarCircle(person.name, person.avatarColor, 28, person.photoURL)
            Text(person.name, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun MentionChip(label: String, onClick: () -> Unit, content: @Composable () -> Unit) = Row(
    Modifier
        .clip(RoundedCornerShape(24.dp))
        .background(composerFill())
        .clickable(onClick = onClick)
        .heightIn(min = 48.dp)
        .widthIn(max = 260.dp)
        .clearAndSetSemantics {
            contentDescription = label
            role = Role.Button
            onClick { onClick(); true }
        }
        .padding(horizontal = 12.dp),
    verticalAlignment = Alignment.CenterVertically,
    horizontalArrangement = Arrangement.spacedBy(8.dp),
) { content() }
