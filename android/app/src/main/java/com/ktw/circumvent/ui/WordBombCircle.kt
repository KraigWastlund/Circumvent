package com.ktw.circumvent.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.BombEvent
import com.ktw.circumvent.model.BombTurn
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.WordBomb
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

private val BombColor = Color(0xFF23262B)
private val FuseColor = Color(0xFFFFB02E)
private val HurryColor = Color(0xFFFF5A3C)

/** Fits the names of this many people below their pictures. */
private const val NAMED_PLAYERS = 8

/** Everyone in the round around the bomb, on an oval as large as there is room for. */
@Composable
internal fun BombCircle(
    round: WordBombContent.Round,
    profile: (String) -> PublicProfile?,
    now: () -> Long,
    modifier: Modifier = Modifier,
) = BoxWithConstraints(modifier, contentAlignment = Alignment.Center) {
    // Next to the keyboard in landscape there is only room for the bomb.
    if (maxHeight < 140.dp) {
        Bomb(round.turn, round.last, min(maxHeight, maxWidth), now)
        return@BoxWithConstraints
    }
    val count = round.players.size
    val hasNames = count <= NAMED_PLAYERS && maxHeight >= 260.dp
    val below = if (hasNames) 34.dp * LocalDensity.current.fontScale else 12.dp
    // On a circle this large, neighbors don't touch.
    val shorter = min(maxWidth, maxHeight - below)
    val avatar = (shorter.value * minOf(0.2f, 2.2f / (count + 2))).coerceIn(22f, 60f).dp
    val across = ((maxWidth - avatar - 8.dp) / 2).coerceIn(0.dp, 170.dp)
    val down = ((maxHeight - avatar - below) / 2).coerceIn(0.dp, 170.dp)
    val bomb = ((min(across, down) - avatar / 2) * 1.7f).coerceIn(56.dp, 170.dp)
    round.players.forEachIndexed { index, player ->
        val angle = 2 * PI * index / count - PI / 2
        PlayerInCircle(
            player,
            profile(player.uid),
            avatar,
            hasNames,
            Modifier.absoluteOffset(across * cos(angle).toFloat(), down * sin(angle).toFloat()),
        )
    }
    Bomb(round.turn, round.last, bomb, now)
}

@Composable
private fun PlayerInCircle(
    player: BombPlayer,
    profile: PublicProfile?,
    size: Dp,
    hasName: Boolean,
    modifier: Modifier,
) = Column(
    modifier.alpha(if (player.lives == 0) 0.35f else 1f).clearAndSetSemantics { contentDescription = player.spoken },
    horizontalAlignment = Alignment.CenterHorizontally,
    verticalArrangement = Arrangement.spacedBy(2.dp),
) {
    val ring by animateColorAsState(if (player.hasBomb) HurryColor else Color.Transparent, label = "holder")
    Box(Modifier.border(3.dp, ring, CircleShape).padding(4.dp)) {
        AvatarCircle(
            profile?.displayName ?: player.name,
            profile?.avatarColor ?: AvatarPalette.colors.first(),
            (size.value - 8).toInt(),
            profile?.photoURL,
        )
    }
    player.lives?.let { Lives(it) }
    if (hasName) {
        Text(
            player.name,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = if (player.hasBomb) FontWeight.Bold else FontWeight.Normal,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.widthIn(max = 72.dp),
        )
    }
}

@Composable
private fun Lives(left: Int) {
    val full = MaterialTheme.colorScheme.error
    val empty = MaterialTheme.colorScheme.outlineVariant
    Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        repeat(WordBomb.LIVES) { index ->
            Canvas(Modifier.size(6.dp)) { drawCircle(if (index < left) full else empty) }
        }
    }
}

/** The letters, inside a ring that burns down. */
@Composable
private fun Bomb(turn: BombTurn, last: BombEvent?, size: Dp, now: () -> Long) {
    var time by remember(turn) { mutableLongStateOf(now()) }
    LaunchedEffect(turn) {
        while (time < turn.endsAt) withFrameMillis { time = now() }
    }
    val length = (turn.endsAt - turn.startsAt).coerceAtLeast(1)
    val left = ((turn.endsAt - time).toFloat() / length).coerceIn(0f, 1f)
    val isHurry = left < WordBomb.HURRY_SHARE
    val waitsMs = turn.startsAt - time
    val face = when {
        // The first turn of a round counts down; after a bang there is a moment to look at it.
        waitsMs > 0 && last == null -> ((waitsMs + 999) / 1000).toString()
        waitsMs > 0 && last is BombEvent.Boom -> "💥"
        else -> WordBombTexts.capitals(turn.combo)
    }
    Box(
        Modifier
            .size(size)
            .graphicsLayer {
                // Trembles once it gets close.
                val beat = if (isHurry && left > 0) sin(time / 60.0).toFloat() * 0.03f else 0f
                scaleX = 1 + beat
                scaleY = 1 + beat
            }
            .clearAndSetSemantics { contentDescription = "The letters are ${turn.combo.toList().joinToString(" ").uppercase()}" },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val stroke = this.size.minDimension * 0.07f
            val inset = stroke / 2
            val ring = Size(this.size.width - stroke, this.size.height - stroke)
            val color = if (isHurry) HurryColor else FuseColor
            drawCircle(BombColor, radius = this.size.minDimension / 2 - stroke * 1.4f)
            drawArc(color.copy(alpha = 0.2f), 0f, 360f, false, Offset(inset, inset), ring, style = Stroke(stroke))
            drawArc(color, -90f, 360f * left, false, Offset(inset, inset), ring, style = Stroke(stroke, cap = StrokeCap.Round))
            if (left > 0) {
                val angle = (-90 + 360 * left) * PI / 180
                val radius = this.size.minDimension / 2 - inset
                val spark = Offset(center.x + radius * cos(angle).toFloat(), center.y + radius * sin(angle).toFloat())
                drawCircle(Color.White, stroke * 0.55f, spark)
            }
        }
        // As large as fits, whatever the phone's text size is.
        val fontSize = with(LocalDensity.current) { (size * minOf(0.34f, 0.95f / face.length.coerceAtLeast(1))).toSp() }
        Text(face, color = Color.White, fontSize = fontSize, lineHeight = fontSize, fontWeight = FontWeight.Black, maxLines = 1)
    }
}

/** A flash and a buzz each time the bomb goes off. */
@Composable
internal fun Bang(moment: BombMoment, size: Dp) {
    val haptics = LocalHapticFeedback.current
    val progress = remember { Animatable(1f) }
    // Not for a bang from before the screen opened.
    val opened = remember { moment }
    LaunchedEffect(moment) {
        if (!moment.isBoom || moment == opened) return@LaunchedEffect
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        progress.snapTo(0f)
        progress.animateTo(1f, tween(durationMillis = 700))
    }
    if (progress.value >= 1f) return
    Canvas(Modifier.size(size)) {
        val grown = progress.value
        val radius = this.size.minDimension / 2 * (0.4f + 1.6f * grown)
        drawCircle(HurryColor.copy(alpha = 0.7f * (1 - grown)), radius)
        drawCircle(FuseColor.copy(alpha = 0.9f * (1 - grown)), radius * 0.6f)
        repeat(12) { spark ->
            val angle = 2 * PI * spark / 12
            val at = Offset(center.x + radius * 1.15f * cos(angle).toFloat(), center.y + radius * 1.15f * sin(angle).toFloat())
            drawCircle(FuseColor.copy(alpha = 1 - grown), this.size.minDimension * 0.04f, at)
        }
    }
}
