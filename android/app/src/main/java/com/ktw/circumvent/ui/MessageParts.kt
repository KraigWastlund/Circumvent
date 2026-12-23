package com.ktw.circumvent.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.util.MediaViewerTarget
import com.ktw.circumvent.util.MessageLinks
import com.ktw.circumvent.util.TapbackAggregate
import com.ktw.circumvent.util.TapbackLogic

// What a message is made of in every thread style.

/** A message's words with tappable links. */
internal data class MessageText(val text: AnnotatedString, val hasLinks: Boolean)

@Composable
internal fun rememberMessageText(text: String, color: Color): MessageText {
    val context = LocalContext.current
    return remember(text, color, context) {
        val links = MessageLinks.find(text)
        MessageText(linkedText(text, links, color) { openMessageLink(context, it) }, links.isNotEmpty())
    }
}

/** Opens the message menu. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Modifier.messageLongPress(hasLinks: Boolean, onLongPress: () -> Unit): Modifier =
    if (hasLinks) onLongPressOverLinks(onLongPress) else combinedClickable(onClick = {}, onLongClick = onLongPress)

/** Whether [MessageAttachment] shows this message; otherwise it is text. */
internal val Message.hasAttachment: Boolean
    get() = gif != null || isVoice || MediaViewerTarget.of(this) != null

/** The photo, video, GIF or voice message. */
@Composable
internal fun MessageAttachment(
    message: Message,
    currentUid: String,
    voiceColors: BubbleColors,
    onOpenMedia: () -> Unit,
    onLongPress: () -> Unit,
    compactVoice: Boolean = false,
) {
    val media = MediaViewerTarget.of(message)
    when {
        media != null -> MediaBubble(message, media, onOpen = onOpenMedia, onLongPress = onLongPress)
        message.gif != null -> GifBubble(message.gif, onLongPress = onLongPress)
        message.isVoice -> VoiceMessageBubble(message, currentUid, voiceColors, onLongPress, compactVoice)
    }
}

/** Reaction counts under a message; tap one to see who reacted. Nothing when there are none. */
@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
internal fun ReactionCounts(
    message: Message,
    currentUid: String,
    onInspect: (TapbackAggregate) -> Unit,
    modifier: Modifier = Modifier,
) {
    val aggregates = TapbackLogic.aggregates(message.tapbacks, currentUid)
    if (aggregates.isEmpty()) return
    val isOverPhoto = LocalThreadSurface.current.isOverPhoto
    val shape = RoundedCornerShape(12.dp)
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
        modifier = modifier,
    ) {
        aggregates.forEach { item ->
            Text(
                "${item.tapback.emoji} ${item.count}",
                style = MaterialTheme.typography.labelSmall,
                modifier = Modifier
                    .background(
                        if (item.includesCurrentUser && !isOverPhoto) {
                            MaterialTheme.colorScheme.primary.copy(alpha = 0.18f)
                        } else {
                            MaterialTheme.colorScheme.surfaceVariant
                        },
                        shape,
                    )
                    // The tint for your own is too faint over a photo.
                    .then(
                        if (item.includesCurrentUser && isOverPhoto) {
                            Modifier.border(1.5.dp, MaterialTheme.colorScheme.primary, shape)
                        } else {
                            Modifier
                        },
                    )
                    .combinedClickable(onClick = { onInspect(item) }, onLongClick = {})
                    .padding(horizontal = 6.dp, vertical = 3.dp),
            )
        }
    }
}
