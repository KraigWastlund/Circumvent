package com.ktw.circumvent.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.util.MediaViewerTarget
import com.ktw.circumvent.util.TapbackAggregate
import com.ktw.circumvent.util.TapbackLogic

// What a message is made of in every thread style.

/** Opens the message menu. A tap plays the message's [effect], unless it is on a link. TalkBack says it has one. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Modifier.messageLongPress(hasLinks: Boolean, onLongPress: () -> Unit, effect: RowEffect? = null): Modifier =
    if (hasLinks) {
        onLongPressOverLinks(onLongPress).then(if (effect == null) Modifier else Modifier.tapsBesideLinks(effect))
    } else {
        combinedClickable(onClickLabel = effect?.tapLabel, onClick = { effect?.tap() }, onLongClick = onLongPress)
            .then(if (effect == null) Modifier else Modifier.semantics { stateDescription = effect.description })
    }

@Composable
private fun Modifier.tapsBesideLinks(effect: RowEffect): Modifier {
    val current by rememberUpdatedState(effect)
    // Merged, as the words can be inside the part that takes the taps.
    return semantics(mergeDescendants = true) {
        stateDescription = effect.description
        onClick(effect.tapLabel) {
            current.tap()
            true
        }
    }.pointerInput(Unit) { detectTapGestures { current.tap() } }
}

/** Whether [MessageAttachment] shows this message; otherwise it is text. */
internal val Message.hasAttachment: Boolean
    get() = gif != null || game != null || isVoice || MediaViewerTarget.of(this) != null

/** The photo, video, GIF, game or voice message. [game] goes with a game's card. */
@Composable
internal fun MessageAttachment(
    message: Message,
    currentUid: String,
    voiceColors: BubbleColors,
    onOpenMedia: () -> Unit,
    onLongPress: () -> Unit,
    compactVoice: Boolean = false,
    game: GameCardInfo? = null,
) {
    val media = MediaViewerTarget.of(message)
    when {
        media != null -> MediaBubble(message, media, onOpen = onOpenMedia, onLongPress = onLongPress)
        message.gif != null -> GifBubble(message.gif, onLongPress = onLongPress)
        message.game != null -> game?.let { GameCard(it, voiceColors, onLongPress) }
        message.isVoice -> VoiceMessageBubble(message, currentUid, voiceColors, onLongPress, compactVoice)
    }
}

/**
 * Reaction counts under a message; tap one to see who reacted. Animates the ones that change while
 * the message is on screen. Takes no room when there are none, but a parent's `spacedBy` would still
 * leave a gap for it, so put the space around the counts in [modifier].
 */
@Composable
internal fun ReactionCounts(
    message: Message,
    currentUid: String,
    onInspect: (TapbackAggregate) -> Unit,
    modifier: Modifier = Modifier,
) {
    // By message, as a row on screen can be handed another one.
    key(message.id) {
        val firstLook = remember { FirstLook() }
        Box(Modifier.animatedHeight()) {
            val aggregates = TapbackLogic.aggregates(message.tapbacks, currentUid)
            if (aggregates.isNotEmpty()) ReactionPills(aggregates, animateNew = !firstLook.isOn, onInspect, modifier)
        }
        SideEffect { firstLook.isOn = false }
    }
}

/** On until a message's reactions have been shown once: those were there already. */
private class FirstLook(var isOn: Boolean = true)

@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
private fun ReactionPills(
    aggregates: List<TapbackAggregate>,
    animateNew: Boolean,
    onInspect: (TapbackAggregate) -> Unit,
    modifier: Modifier,
) {
    val isOverPhoto = LocalThreadSurface.current.isOverPhoto
    val shape = RoundedCornerShape(12.dp)
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
        modifier = modifier,
    ) {
        aggregates.forEach { item ->
            key(item.tapback) {
                Text(
                    "${item.tapback.emoji} ${item.count}",
                    style = MaterialTheme.typography.labelSmall,
                    modifier = Modifier
                        .reactionPop(item.count, isNew = animateNew)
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
}
