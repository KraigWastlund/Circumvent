package com.ktw.circumvent.ui

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PriorityHigh
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.ktw.circumvent.data.VoicePlayer
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.util.MediaDuration
import com.ktw.circumvent.util.PendingMedia
import com.ktw.circumvent.util.VoiceQueue
import com.ktw.circumvent.util.VoiceWaveform
import kotlin.math.max

private val WAVEFORM_WIDTH = 150.dp
private val COMPACT_WAVEFORM_WIDTH = 120.dp

/**
 * Connects the open chat to the voice player, and stops it when the chat closes. With [playNew], a
 * voice message that comes in plays by itself.
 */
@Composable
fun VoicePlaybackInThread(
    chatId: String,
    messages: List<Message>,
    currentUid: String,
    playNew: Boolean,
    isRecording: Boolean,
) {
    val player = VoicePlayer.shared
    val activity = LocalActivity.current
    val view = LocalView.current

    val currentPlayNew by rememberUpdatedState(playNew)
    LifecycleEventEffect(Lifecycle.Event.ON_START) { player.returnToThread() }
    LaunchedEffect(chatId, messages, currentUid) {
        player.setThread(chatId, messages, currentUid, currentPlayNew)
    }
    // Turning the phone also closes and opens the screen, but the sound goes on.
    DisposableEffect(chatId) {
        onDispose { if (activity?.isChangingConfigurations != true) player.leaveThread(chatId) }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) {
        if (activity?.isChangingConfigurations != true) player.interrupt()
    }
    // Otherwise a long message would stop when the screen turns off by itself.
    DisposableEffect(view, player.isPlaying, isRecording) {
        view.keepScreenOn = player.isPlaying || isRecording
        onDispose { view.keepScreenOn = false }
    }
}

/** Play button, waveform to tap or drag, length, a dot until played, and the speed. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun VoiceMessageBubble(
    message: Message,
    currentUid: String,
    colors: BubbleColors,
    onLongPress: () -> Unit,
    /** Smaller, for the Compact thread style. */
    compact: Boolean = false,
) {
    val waveformWidth = if (compact) COMPACT_WAVEFORM_WIDTH else WAVEFORM_WIDTH
    val player = VoicePlayer.shared
    val isCurrent = player.currentId == message.id
    // Where the finger is while dragging.
    var scrub by remember(message.id) { mutableStateOf<Float?>(null) }
    val duration = player.durationSeconds.takeIf { isCurrent && it > 0 } ?: message.durationSeconds ?: 0.0
    val progress = scrub ?: if (isCurrent) player.progress else 0f

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .clip(RoundedCornerShape(18.dp))
            .background(colors.fill)
            .combinedClickable(onLongClickLabel = "React", onClick = {}, onLongClick = onLongPress)
            .semantics { contentDescription = "Voice message, ${MediaDuration.label(duration)}" }
            .padding(start = 8.dp, end = 12.dp, top = if (compact) 5.dp else 8.dp, bottom = if (compact) 5.dp else 8.dp),
    ) {
        PlayButton(message, isCurrent, colors, onLongPress)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Waveform(
                message,
                progress,
                duration,
                colors.text,
                Modifier.size(waveformWidth, if (compact) 18.dp else 24.dp),
                onScrub = { scrub = it },
                onLongPress = onLongPress,
            )
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                // Always as high as the speed button, so the chat doesn't move when that appears.
                modifier = Modifier
                    .width(waveformWidth)
                    .height(with(LocalDensity.current) { 18.sp.toDp() }),
            ) {
                Text(
                    MediaDuration.label(if (isCurrent || scrub != null) progress * duration else duration),
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.text,
                    maxLines = 1,
                )
                if (VoiceQueue.isUnplayed(message, currentUid, player.playedIds)) {
                    Box(
                        Modifier
                            .size(6.dp)
                            .background(colors.text, CircleShape)
                            .semantics { contentDescription = "Not played" },
                    )
                }
                if (player.failedId == message.id) {
                    Text(
                        "Couldn't play",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (isCurrent) {
                    Spacer(Modifier.weight(1f))
                    Text(
                        player.rate.label,
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.solid,
                        maxLines = 1,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(colors.text)
                            .clickable(onClickLabel = "Change the speed", role = Role.Button, onClick = player::cycleRate)
                            .semantics { contentDescription = "Playback speed ${player.rate.label}" }
                            .padding(horizontal = 8.dp),
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun PlayButton(message: Message, isCurrent: Boolean, colors: BubbleColors, onLongPress: () -> Unit) {
    val player = VoicePlayer.shared
    val isPlaying = isCurrent && player.isPlaying
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(36.dp)
            .clip(CircleShape)
            .background(colors.text)
            .combinedClickable(
                role = Role.Button,
                onLongClickLabel = "React",
                onLongClick = onLongPress,
                onClick = { player.togglePlay(message) },
            )
            .semantics { contentDescription = if (isPlaying) "Pause" else "Play voice message" },
    ) {
        if (isCurrent && player.isLoading) {
            CircularProgressIndicator(Modifier.size(20.dp), color = colors.solid, strokeWidth = 2.dp)
        } else {
            Icon(
                when {
                    player.failedId == message.id -> Icons.Filled.Refresh
                    isPlaying -> Icons.Filled.Pause
                    else -> Icons.Filled.PlayArrow
                },
                contentDescription = null,
                tint = colors.solid,
                modifier = Modifier.size(24.dp),
            )
        }
    }
}

@Composable
private fun Waveform(
    message: Message,
    progress: Float,
    durationSeconds: Double,
    color: Color,
    modifier: Modifier,
    /** The place under the finger, or null when it's lifted. */
    onScrub: (Float?) -> Unit,
    onLongPress: () -> Unit,
) {
    val levels = remember(message.waveform) { VoiceWaveform.decode(message.waveform) }
    val currentMessage by rememberUpdatedState(message)
    val currentOnLongPress by rememberUpdatedState(onLongPress)
    Canvas(
        modifier
            .pointerInput(message.id) {
                detectTapGestures(
                    onLongPress = { currentOnLongPress() },
                    onTap = { VoicePlayer.shared.seek(currentMessage, it.x / size.width) },
                )
            }
            .pointerInput(message.id) {
                var fraction = 0f
                detectHorizontalDragGestures(
                    onDragStart = {
                        fraction = (it.x / size.width).coerceIn(0f, 1f)
                        onScrub(fraction)
                    },
                    onDragCancel = { onScrub(null) },
                    onDragEnd = {
                        VoicePlayer.shared.seek(currentMessage, fraction)
                        onScrub(null)
                    },
                ) { change, _ ->
                    fraction = (change.position.x / size.width).coerceIn(0f, 1f)
                    onScrub(fraction)
                }
            }
            .semantics {
                contentDescription = "Playback position"
                stateDescription =
                    "${MediaDuration.label(progress * durationSeconds)} of ${MediaDuration.label(durationSeconds)}"
                progressBarRangeInfo = ProgressBarRangeInfo(progress, 0f..1f)
                setProgress { target ->
                    VoicePlayer.shared.seek(currentMessage, target)
                    true
                }
            },
    ) {
        drawVoiceWaveform(levels, color, progress)
    }
}

/** A message's waveform; flat when [levels] is empty. The part before [progress] is solid. */
private fun DrawScope.drawVoiceWaveform(levels: List<Float>, color: Color, progress: Float) =
    drawVoiceBars(color, progress, barWidth = 2.5.dp, spacing = 2.dp) { count ->
        if (levels.isEmpty()) List(count) { 0.15f } else VoiceWaveform.resample(levels, count)
    }

/** [bars] gets how many fit. */
internal fun DrawScope.drawVoiceBars(
    color: Color,
    progress: Float,
    barWidth: Dp,
    spacing: Dp,
    bars: (Int) -> List<Float>,
) {
    val width = barWidth.toPx()
    val step = width + spacing.toPx()
    val count = max(1, ((size.width + spacing.toPx()) / step).toInt())
    bars(count).forEachIndexed { index, level ->
        val x = index * step
        val height = max(3.dp.toPx(), size.height * level)
        val isPlayed = progress > 0 && x + width / 2 <= size.width * progress
        drawRoundRect(
            color = if (isPlayed) color else color.copy(alpha = 0.35f),
            topLeft = Offset(x, (size.height - height) / 2),
            size = Size(width, height),
            cornerRadius = CornerRadius(width / 2),
        )
    }
}

/** A voice message on its way. The same size as [VoiceMessageBubble], so nothing moves when it's sent. */
@Composable
fun PendingVoiceBubble(item: PendingMedia, colors: BubbleColors) {
    val isFailed = item.phase is PendingMedia.Phase.Failed
    val levels = remember(item.waveform) { VoiceWaveform.decode(item.waveform) }
    val duration = MediaDuration.label(item.durationSeconds ?: 0.0)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            // Paler text would be hard to read over a background photo.
            .alpha(if (LocalThreadSurface.current.isOverPhoto) 1f else if (isFailed) 0.6f else 0.8f)
            .clip(RoundedCornerShape(18.dp))
            .background(colors.fill)
            .clearAndSetSemantics { contentDescription = "Voice message, $duration" }
            .padding(start = 8.dp, end = 12.dp, top = 8.dp, bottom = 8.dp),
    ) {
        Box(Modifier.size(36.dp).background(colors.text, CircleShape), contentAlignment = Alignment.Center) {
            when (val phase = item.phase) {
                is PendingMedia.Phase.Failed ->
                    Icon(Icons.Filled.PriorityHigh, contentDescription = null, tint = colors.solid)
                is PendingMedia.Phase.Uploading -> CircularProgressIndicator(
                    progress = { phase.progress.toFloat() },
                    color = colors.solid,
                    trackColor = colors.solid.copy(alpha = 0.3f),
                    strokeWidth = 2.dp,
                    modifier = Modifier.size(20.dp),
                )
                else -> CircularProgressIndicator(Modifier.size(20.dp), color = colors.solid, strokeWidth = 2.dp)
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Canvas(Modifier.size(WAVEFORM_WIDTH, 24.dp)) { drawVoiceWaveform(levels, colors.text, progress = 0f) }
            Text(
                duration,
                style = MaterialTheme.typography.labelSmall,
                color = colors.text,
                maxLines = 1,
                modifier = Modifier.height(with(LocalDensity.current) { 18.sp.toDp() }),
            )
        }
    }
}
