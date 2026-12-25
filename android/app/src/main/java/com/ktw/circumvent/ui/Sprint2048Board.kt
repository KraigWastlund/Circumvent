package com.ktw.circumvent.ui

import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Slide
import com.ktw.circumvent.model.Sprint2048
import com.ktw.circumvent.model.SprintBoard
import kotlin.math.abs

private const val SIZE = Sprint2048.BOARD_SIZE

/** Short, so the board keeps up with fast swipes. */
private const val SLIDE_MS = 100
private const val POP_MS = 130

/** The space around a tile, in cells. */
private const val INSET = 0.045f

/** Every tile has its own color, from light to dark and then gold. The same in light and dark mode. */
internal fun tileColors(value: Int): MarkColors = when (value) {
    2 -> MarkColors(Color(0xFFEEE4DA), DarkNumber)
    4 -> MarkColors(Color(0xFFECDCB9), DarkNumber)
    8 -> MarkColors(Color(0xFFF5B47C), DarkNumber)
    16 -> MarkColors(Color(0xFFF79A68), DarkNumber)
    32 -> MarkColors(Color(0xFFDD5438), Color.White)
    64 -> MarkColors(Color(0xFFBE3219), Color.White)
    128 -> MarkColors(Color(0xFFF3DB86), DarkNumber)
    256 -> MarkColors(Color(0xFFF2D266), DarkNumber)
    512 -> MarkColors(Color(0xFFF0C847), DarkNumber)
    1024 -> MarkColors(Color(0xFFEDBE2B), DarkNumber)
    2048 -> MarkColors(Color(0xFFE8B100), DarkNumber)
    else -> MarkColors(Color(0xFF5B3E99), Color.White)
}

private val DarkNumber = Color(0xFF3B332B)

/** The highest tile someone reached, beside their score. */
@Composable
internal fun TileBadge(value: Int) {
    val colors = tileColors(value)
    Text(
        value.toString(),
        color = colors.letter,
        style = MaterialTheme.typography.labelMedium,
        fontWeight = FontWeight.Bold,
        maxLines = 1,
        modifier = Modifier.background(colors.fill, RoundedCornerShape(5.dp)).padding(horizontal = 6.dp, vertical = 2.dp),
    )
}

/** Where a tile is drawn, in cells from the top left. */
internal data class DrawnTile(val value: Int, val place: Offset, val scale: Float = 1f)

/** What the board draws right now. Reading [progress] only in the drawing keeps frames cheap. */
internal class SprintAnimator(board: SprintBoard) {
    private sealed interface Scene {
        data class Still(val board: SprintBoard) : Scene

        /** Every tile goes to its new place. */
        data class Slides(val motion: SprintMotion) : Scene

        /** Merged tiles swell for a moment, and the new one grows. */
        data class Pop(val motion: SprintMotion) : Scene
    }

    private var scene by mutableStateOf<Scene>(Scene.Still(board))
    private var progress by mutableFloatStateOf(0f)

    /** In the order to draw them. */
    val tiles: List<DrawnTile>
        get() = when (val scene = scene) {
            is Scene.Still -> scene.board.drawn { 1f }
            is Scene.Slides -> scene.motion.turn.slides.map {
                val from = placeOf(it.from)
                DrawnTile(it.value, from + (placeOf(it.to) - from) * progress)
            }
            is Scene.Pop -> {
                val turn = scene.motion.turn
                turn.board.drawn { cell ->
                    when (cell) {
                        turn.added -> progress
                        in turn.merged -> 1f + 0.15f * 4 * progress * (1 - progress)
                        else -> 1f
                    }
                }
            }
        }

    private fun SprintBoard.drawn(scale: (Int) -> Float) =
        mapIndexedNotNull { cell, value -> if (value == 0) null else DrawnTile(value, placeOf(cell), scale(cell)) }

    private fun placeOf(cell: Int) = Offset((cell % SIZE).toFloat(), (cell / SIZE).toFloat())

    fun rest(board: SprintBoard) {
        scene = Scene.Still(board)
    }

    /** The next move can come at any time and then starts from where this one ends. */
    suspend fun play(motion: SprintMotion) {
        run(Scene.Slides(motion), SLIDE_MS, FastOutSlowInEasing)
        run(Scene.Pop(motion), POP_MS, LinearEasing)
        rest(motion.turn.board)
    }

    /** With animations turned off on the phone, this goes to the end at once. */
    private suspend fun run(next: Scene, millis: Int, easing: Easing) {
        // The scene never shows with the end of the one before it.
        progress = 0f
        scene = next
        animate(0f, 1f, animationSpec = tween(millis, easing = easing)) { value, _ -> progress = value }
    }
}

/** The 4 by 4 tiles, as large as [modifier] lets them be. Touches go to [sprintGestures] on the whole page. */
@Composable
internal fun SprintGrid(content: SprintContent.Board, onSlide: (Slide) -> Unit, modifier: Modifier = Modifier) {
    val view = LocalView.current
    val motion = content.motion
    val animator = remember { SprintAnimator(content.board) }
    // Not again when the game is opened again or the phone turned.
    val shown = remember { motion?.number }
    LaunchedEffect(motion?.number) {
        if (motion == null || motion.number == shown) {
            animator.rest(content.board)
            return@LaunchedEffect
        }
        view.performHapticFeedback(
            if (motion.turn.merged.isEmpty()) HapticFeedbackConstants.CLOCK_TICK else HapticFeedbackConstants.CONTEXT_CLICK,
        )
        animator.play(motion)
    }

    val slide by rememberUpdatedState(onSlide)
    val measurer = rememberTextMeasurer(cacheSize = 32)
    val scheme = MaterialTheme.colorScheme
    // Left is left, whatever the language.
    LeftToRight {
        Spacer(
            modifier
                // The sides are where a swipe would otherwise go back.
                .systemGestureExclusion()
                .semantics {
                    contentDescription = SprintTexts.spoken(content.board)
                    liveRegion = LiveRegionMode.Polite
                    customActions = Slide.entries.map { move ->
                        CustomAccessibilityAction("Slide ${move.name.lowercase()}") {
                            slide(move)
                            true
                        }
                    }
                }
                .drawWithCache {
                    val cell = size.width / SIZE
                    val numbers = mutableMapOf<Int, TextLayoutResult>()
                    fun number(value: Int) = numbers.getOrPut(value) {
                        // Long numbers are smaller, so they fit whatever the font size of the phone.
                        val share = when (value.toString().length) {
                            1, 2 -> 0.46f
                            3 -> 0.38f
                            4 -> 0.3f
                            else -> 0.24f
                        }
                        val style = TextStyle(
                            color = tileColors(value).letter,
                            fontSize = (cell * share).toSp(),
                            fontWeight = FontWeight.Bold,
                        )
                        measurer.measure(value.toString(), style, softWrap = false)
                    }
                    onDrawBehind {
                        repeat(SIZE * SIZE) {
                            square(Offset((it % SIZE).toFloat(), (it / SIZE).toFloat()), cell, scheme.surfaceContainerHighest)
                        }
                        animator.tiles.forEach { tile(it, cell, number(it.value)) }
                    }
                },
        )
    }
}

private fun DrawScope.square(place: Offset, cell: Float, color: Color) = drawRoundRect(
    color,
    topLeft = Offset((place.x + INSET) * cell, (place.y + INSET) * cell),
    size = Size(cell * (1 - 2 * INSET), cell * (1 - 2 * INSET)),
    cornerRadius = CornerRadius(cell * 0.12f),
)

private fun DrawScope.tile(tile: DrawnTile, cell: Float, number: TextLayoutResult) {
    val middle = Offset((tile.place.x + 0.5f) * cell, (tile.place.y + 0.5f) * cell)
    scale(tile.scale, pivot = middle) {
        square(tile.place, cell, tileColors(tile.value).fill)
        drawText(number, topLeft = middle - Offset(number.size.width / 2f, number.size.height / 2f))
    }
}

/** A swipe counts as soon as it is clear which way it goes, not only when the finger is lifted. */
internal suspend fun PointerInputScope.sprintGestures(onSlide: (Slide) -> Unit) = awaitEachGesture {
    val down = awaitFirstDown()
    val threshold = maxOf(24.dp.toPx(), viewConfiguration.touchSlop)
    var moved = Offset.Zero
    var isDone = false
    while (true) {
        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: return@awaitEachGesture
        moved += change.positionChange()
        change.consume()
        // The rest of this swipe does nothing.
        if (!isDone) {
            slideTowards(moved, threshold)?.let {
                isDone = true
                onSlide(it)
            }
        }
        if (!change.pressed) return@awaitEachGesture
    }
}

/** Null while a swipe is too short to tell. */
internal fun slideTowards(moved: Offset, threshold: Float): Slide? = when {
    maxOf(abs(moved.x), abs(moved.y)) < threshold -> null
    abs(moved.x) > abs(moved.y) -> if (moved.x > 0) Slide.RIGHT else Slide.LEFT
    else -> if (moved.y > 0) Slide.DOWN else Slide.UP
}
