package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType

/** What is left of a message deleted for everyone. It has no menu, reactions or status. */
@Composable
internal fun DeletedMessageBubble(text: String, timeText: String, alignment: Alignment.Horizontal = Alignment.Start) {
    val color = MaterialTheme.colorScheme.onSurfaceVariant
    val border = MaterialTheme.colorScheme.outlineVariant
    // Inside a see-through message it already has a backing.
    val backing = if (LocalThreadSurface.current == ThreadSurface.PHOTO) {
        MaterialTheme.colorScheme.surfaceVariant
    } else {
        Color.Transparent
    }
    Column(Modifier.semantics(mergeDescendants = true) {}, horizontalAlignment = alignment) {
        Row(
            Modifier
                .widthIn(max = 280.dp)
                .background(backing, RoundedCornerShape(18.dp))
                .drawBehind {
                    drawRoundRect(
                        border,
                        cornerRadius = CornerRadius(18.dp.toPx()),
                        style = Stroke(
                            1.dp.toPx(),
                            pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx())),
                        ),
                    )
                }
                .padding(horizontal = 12.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.Delete, contentDescription = null, tint = color, modifier = Modifier.size(16.dp))
            Text(text, color = color, fontStyle = FontStyle.Italic, style = MaterialTheme.typography.bodyMedium)
        }
        Text(
            timeText,
            color = color,
            style = MaterialTheme.typography.labelSmall,
            modifier = Modifier.photoChip(),
        )
    }
}

@Composable
internal fun DeleteForEveryoneDialog(message: Message, onDelete: () -> Unit, onDismiss: () -> Unit) {
    val noun = when (message.type) {
        MessageType.IMAGE -> "photo"
        MessageType.VIDEO -> "video"
        MessageType.AUDIO -> "voice message"
        else -> "message"
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Delete for everyone?") },
        text = {
            Text(
                if (message.game == null) {
                    "This removes the $noun for everyone in this chat."
                } else {
                    "This removes the game for everyone in this chat. Nobody can play it or see its results after that."
                },
            )
        },
        confirmButton = {
            TextButton(onClick = onDelete) { Text("Delete", color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
