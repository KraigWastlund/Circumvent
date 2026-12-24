package com.ktw.circumvent.ui

import android.animation.ValueAnimator
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ktw.circumvent.model.MessageEffect
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.pow
import kotlin.math.sin
import kotlin.random.Random

/** False with "Remove animations" in the phone's settings. */
internal fun animationsAreOn(): Boolean = ValueAnimator.areAnimatorsEnabled()

/**
 * Plays the effects over the chat, and runs the clock for those that move the messages. Goes on top
 * of the messages; touches pass through.
 */
@Composable
internal fun EffectOverlay(effects: MessageEffects, modifier: Modifier = Modifier) {
    val play = effects.playing ?: return
    var bounds by remember { mutableStateOf(Rect.Zero) }
    LaunchedEffect(play) {
        val duration = EffectMotion.duration(play.effect)
        val start = withFrameNanos { it }
        do {
            val time = withFrameNanos { (it - start) / 1e9f }
            effects.time = time
        } while (time < duration)
        effects.finished(play)
    }
    val bits = remember(play) { Random(play.messageId.hashCode()).let { random -> List(90) { EffectBit(random) } } }
    val measurer = rememberTextMeasurer()
    val kiss = remember(measurer) { measurer.measure("💋", TextStyle(fontSize = 40.sp)) }
    Canvas(modifier.onGloballyPositioned { bounds = it.boundsInRoot() }.clipToBounds()) {
        val target = effects.target?.translate(-bounds.left, -bounds.top)
        drawEffect(play.effect, effects.time, bits, target, kiss)
    }
}

/** The random part of one piece of confetti, one snowflake and so on. All from 0 to 1. */
internal class EffectBit(random: Random) {
    val x = random.nextFloat()
    val y = random.nextFloat()
    val delay = random.nextFloat()
    val speed = random.nextFloat()
    val size = random.nextFloat()
    val phase = random.nextFloat()
}

private val PartyColors = listOf(
    Color(0xFFFF3B5C), Color(0xFFFFB300), Color(0xFF29C46A), Color(0xFF2E9BFF), Color(0xFFB04CFF), Color(0xFFFF7A2E),
)

private fun partyColor(index: Int) = PartyColors[index % PartyColors.size]

private const val TURN = 2 * PI.toFloat()

/** @param target The message the effect belongs to, when it is on screen. */
internal fun DrawScope.drawEffect(
    effect: MessageEffect,
    time: Float,
    bits: List<EffectBit>,
    target: Rect?,
    kiss: TextLayoutResult,
) {
    val fade = EffectMotion.fade(effect, time)
    when (effect) {
        MessageEffect.CONFETTI -> confetti(time, bits, fade)
        MessageEffect.BALLOONS -> balloons(time, bits.take(16))
        MessageEffect.FIREWORKS -> fireworks(time, bits)
        MessageEffect.BOOM -> boom(time, bits, target?.center ?: center)
        MessageEffect.HEARTS -> hearts(time, bits.take(26), fade)
        MessageEffect.KISS -> kisses(time, bits.take(12), kiss)
        MessageEffect.LASERS -> lasers(time, bits.take(8), fade)
        MessageEffect.DISCO -> disco(time, bits.take(18), fade)
        MessageEffect.SNOW -> snow(time, bits, fade)
        MessageEffect.STARS -> stars(time, bits.take(45), fade)
        MessageEffect.SPOTLIGHT -> if (target != null) spotlight(target, fade)
        MessageEffect.SHOUT, MessageEffect.SLAM, MessageEffect.INVISIBLE_INK -> Unit
    }
}

private fun DrawScope.confetti(time: Float, bits: List<EffectBit>, fade: Float) =
    bits.forEachIndexed { index, bit ->
        val falling = time - bit.delay * 1.2f
        if (falling <= 0) return@forEachIndexed
        val piece = Size((6 + 5 * bit.size).dp.toPx(), (9 + 6 * bit.size).dp.toPx())
        val x = bit.x * size.width + 14.dp.toPx() * sin(TURN * (falling * 0.6f + bit.phase))
        val y = -piece.height + falling * (0.42f + 0.35f * bit.speed) * size.height
        rotate(360 * (bit.phase + falling * (bit.speed - 0.5f)), Offset(x, y)) {
            // Turning over, so it looks thinner now and then.
            val height = piece.height * (0.2f + 0.8f * abs(cos(TURN * (falling + bit.phase))))
            drawRect(partyColor(index), Offset(x - piece.width / 2, y - height / 2), Size(piece.width, height), fade)
        }
    }

private fun DrawScope.balloons(time: Float, bits: List<EffectBit>) = bits.forEachIndexed { index, bit ->
    val rising = time - bit.delay * 1.3f
    if (rising <= 0) return@forEachIndexed
    val balloon = Size((44 + 22 * bit.size).dp.toPx(), (54 + 28 * bit.size).dp.toPx())
    val string = 46.dp.toPx()
    val way = size.height + balloon.height + string
    val x = (0.06f + 0.88f * bit.x) * size.width + 10.dp.toPx() * sin(TURN * (rising * 0.35f + bit.phase))
    val y = size.height + balloon.height / 2 - rising * (0.34f + 0.2f * bit.speed) * way
    val color = partyColor(index)
    val knot = y + balloon.height / 2
    val line = Path().apply {
        moveTo(x, knot)
        quadraticTo(x + 8.dp.toPx(), knot + string / 2, x, knot + string)
    }
    drawPath(line, Color.Gray.copy(alpha = 0.7f), style = Stroke(1.2.dp.toPx()))
    drawOval(color.copy(alpha = 0.92f), Offset(x - balloon.width / 2, y - balloon.height / 2), balloon)
    val shine = Size(balloon.width * 0.2f, balloon.height * 0.26f)
    drawOval(Color.White.copy(alpha = 0.5f), Offset(x - balloon.width * 0.28f, y - balloon.height * 0.32f), shine)
}

private fun DrawScope.fireworks(time: Float, bits: List<EffectBit>) = repeat(7) { burst ->
    val place = bits[burst]
    val progress = (time - burst * 0.4f) / 1.3f
    if (progress <= 0 || progress >= 1) return@repeat
    val middle = Offset((0.15f + 0.7f * place.x) * size.width, (0.12f + 0.45f * place.y) * size.height)
    val reach = (80 + 60 * place.size).dp.toPx()
    fun spark(angle: Float, far: Float, at: Float) =
        middle + Offset(cos(angle), sin(angle)) * (reach * far * (1 - (1 - at).pow(3))) + Offset(0f, 34.dp.toPx() * at * at)
    repeat(28) { index ->
        val angle = TURN * index / 28 + place.phase
        val far = if (index % 2 == 0) 1f else 0.65f
        val color = partyColor(burst + index % 2).copy(alpha = 1 - progress * progress)
        val head = spark(angle, far, progress)
        drawLine(color, spark(angle, far, (progress - 0.1f).coerceAtLeast(0f)), head, 2.dp.toPx(), StrokeCap.Round)
        drawCircle(color, 2.6.dp.toPx(), head)
    }
}

private fun DrawScope.boom(time: Float, bits: List<EffectBit>, from: Offset) {
    val progress = (time / EffectMotion.duration(MessageEffect.BOOM)).coerceIn(0f, 1f)
    val spread = 1 - (1 - progress).pow(3)
    // One flash.
    val flash = (1 - time / 0.35f).coerceIn(0f, 1f)
    if (flash > 0) drawRect(Color(0xFFFFE9B0), alpha = 0.75f * flash)
    val ring = size.maxDimension * 0.7f * spread
    drawCircle(Color(0xFFFF9D2E), ring, from, alpha = 0.7f * (1 - progress), style = Stroke((18 * (1 - progress)).dp.toPx()))
    bits.forEachIndexed { index, bit ->
        val angle = TURN * bit.x
        val far = size.maxDimension * (0.15f + 0.55f * bit.speed) * spread
        val at = from + Offset(cos(angle), sin(angle)) * far + Offset(0f, 90.dp.toPx() * progress * progress)
        val color = listOf(Color(0xFFFF5A1F), Color(0xFFFFB300), Color(0xFFE53935), Color(0xFF6B6B6B))[index % 4]
        drawCircle(color, (3 + 7 * bit.size).dp.toPx() * (1 - 0.6f * progress), at, 1 - progress * progress)
    }
}

/** One unit wide and high, around its middle. */
private val HeartShape = Path().apply {
    moveTo(0f, 0.45f)
    cubicTo(-0.75f, -0.05f, -0.45f, -0.55f, 0f, -0.22f)
    cubicTo(0.45f, -0.55f, 0.75f, -0.05f, 0f, 0.45f)
    close()
}

private fun DrawScope.hearts(time: Float, bits: List<EffectBit>, fade: Float) = bits.forEachIndexed { index, bit ->
    val rising = time - bit.delay * 1.6f
    if (rising <= 0) return@forEachIndexed
    val width = (22 + 30 * bit.size).dp.toPx()
    val x = bit.x * size.width + 16.dp.toPx() * sin(TURN * (rising * 0.5f + bit.phase))
    val y = size.height + width - rising * (0.32f + 0.25f * bit.speed) * size.height
    val color = listOf(Color(0xFFE8274B), Color(0xFFFF5C8A), Color(0xFFFF8FB1))[index % 3]
    translate(x, y) { scale(width, width, Offset.Zero) { drawPath(HeartShape, color, 0.92f * fade) } }
}

private fun DrawScope.kisses(time: Float, bits: List<EffectBit>, kiss: TextLayoutResult) = bits.forEach { bit ->
    val drifting = time - bit.delay * 1.4f
    if (drifting <= 0) return@forEach
    val width = kiss.size.width.toFloat()
    val x = -width + drifting * (0.5f + 0.25f * bit.speed) * (size.width + 2 * width)
    val y = (0.08f + 0.8f * bit.y) * size.height + 22.dp.toPx() * sin(TURN * (drifting * 0.4f + bit.phase))
    rotate(-18 + 30 * bit.phase, Offset(x, y)) {
        scale(0.7f + 0.8f * bit.size, Offset(x, y)) {
            drawText(kiss, topLeft = Offset(x - width / 2, y - kiss.size.height / 2))
        }
    }
}

private fun DrawScope.lasers(time: Float, bits: List<EffectBit>, fade: Float) {
    drawRect(Color.Black, alpha = 0.3f * fade)
    bits.forEachIndexed { index, bit ->
        val fromTop = index % 2 == 0
        val start = Offset(size.width * (index + 0.5f) / bits.size, if (fromTop) 0f else size.height)
        val swing = 0.9f * sin(TURN * (time * (0.25f + 0.2f * bit.speed) + bit.phase))
        val length = size.height + size.width
        val end = start + Offset(sin(swing), if (fromTop) cos(swing) else -cos(swing)) * length
        drawLine(partyColor(index), start, end, 9.dp.toPx(), alpha = 0.35f * fade)
        drawLine(partyColor(index), start, end, 4.dp.toPx(), alpha = 0.8f * fade)
        drawLine(Color.White, start, end, 1.2.dp.toPx(), alpha = 0.9f * fade)
    }
}

private fun DrawScope.disco(time: Float, bits: List<EffectBit>, fade: Float) {
    val beat = time * EffectMotion.DISCO_COLORS_PER_SECOND
    val index = floor(beat).toInt()
    // Fades from one color to the next instead of switching.
    val color = lerp(partyColor(index), partyColor(index + 1), ((beat - index) * 2 - 1).coerceAtLeast(0f))
    drawRect(color, alpha = 0.32f * fade)
    bits.forEachIndexed { spot, bit ->
        val angle = TURN * (time * (0.08f + 0.1f * bit.speed) + bit.phase)
        val at = Offset(
            size.width * (bit.x + 0.22f * cos(angle)),
            size.height * (bit.y + 0.14f * sin(angle)),
        )
        val radius = (26 + 34 * bit.size).dp.toPx()
        val light = lerp(partyColor(spot), Color.White, 0.4f)
        drawCircle(Brush.radialGradient(listOf(light, light.copy(alpha = 0f)), at, radius), radius, at, 0.75f * fade)
    }
}

private fun DrawScope.snow(time: Float, bits: List<EffectBit>, fade: Float) {
    // A winter evening, so white flakes show on a light background.
    drawRect(Color(0xFF2B4C75), alpha = 0.35f * fade)
    bits.forEach { bit ->
        // Already falling all over when it fades in.
        val fallen = (bit.y + time * (0.1f + 0.14f * bit.speed)) % 1f
        val radius = (2 + 4 * bit.size).dp.toPx()
        val x = bit.x * size.width + 16.dp.toPx() * sin(TURN * (time * 0.25f + bit.phase))
        drawCircle(Color.White, radius, Offset(x, -radius + fallen * (size.height + 2 * radius)), 0.95f * fade)
    }
}

private val StarShape = Path().apply {
    moveTo(0f, -0.5f)
    quadraticTo(0.06f, -0.06f, 0.5f, 0f)
    quadraticTo(0.06f, 0.06f, 0f, 0.5f)
    quadraticTo(-0.06f, 0.06f, -0.5f, 0f)
    quadraticTo(-0.06f, -0.06f, 0f, -0.5f)
    close()
}

private fun DrawScope.stars(time: Float, bits: List<EffectBit>, fade: Float) {
    drawRect(Color(0xFF0B1038), alpha = 0.4f * fade)
    bits.forEach { bit ->
        val twinkle = sin(PI.toFloat() * (time * (0.5f + 0.5f * bit.speed) + bit.phase)).let { it * it }
        val width = (14 + 22 * bit.size).dp.toPx() * (0.5f + 0.5f * twinkle)
        translate(bit.x * size.width, bit.y * size.height) {
            scale(width, width, Offset.Zero) { drawPath(StarShape, Color(0xFFFFE27A), twinkle * fade) }
        }
    }
}

private fun DrawScope.spotlight(target: Rect, fade: Float) {
    val lit = RoundRect(target.inflate(10.dp.toPx()), CornerRadius(24.dp.toPx()))
    val dark = Path().apply {
        fillType = PathFillType.EvenOdd
        addRect(Rect(Offset.Zero, size))
        addRoundRect(lit)
    }
    drawPath(dark, Color.Black, 0.78f * fade)
    val edge = Path().apply { addRoundRect(lit) }
    drawPath(edge, Color(0xFFFFE9A8), 0.35f * fade, Stroke(8.dp.toPx()))
    drawPath(edge, Color(0xFFFFF4D0), 0.9f * fade, Stroke(2.dp.toPx()))
}
