package com.ktw.circumvent.ui

import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import com.ktw.circumvent.model.Gem
import com.ktw.circumvent.model.GemAction
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.GemBoard
import com.ktw.circumvent.model.GemMove
import com.ktw.circumvent.model.GemStep
import kotlin.math.abs
import kotlin.math.sqrt

private const val SIZE = GemBlitz.BOARD_SIZE

private const val SWAP_MS = 170
private const val CLEAR_MS = 230

/** A fall of the whole board. Shorter ones take less, as everything falls equally fast. */
private const val LONGEST_FALL_MS = 460
private const val SHUFFLE_MS = 320

/** What the board draws right now; how far along it is goes from 0 to 1. */
internal sealed interface GemScene {
    /** Nothing moves. */
    data class Still(val board: GemBoard) : GemScene

    /** The gems of [move] go to each other's place. */
    data class Swap(val board: GemBoard, val move: GemMove) : GemScene

    data class Clear(val board: GemBoard, val step: GemStep, val cascade: Int) : GemScene

    data class Fall(val step: GemStep, val cascade: Int) : GemScene

    /** All gems shrink, or with [isDealing] grow in their new places. */
    data class Shuffle(val board: GemBoard, val isDealing: Boolean) : GemScene
}

/** Plays a [GemMotion] step by step. Reading [progress] only in the drawing keeps frames cheap. */
internal class GemAnimator(board: GemBoard, score: Int) {
    var scene by mutableStateOf<GemScene>(GemScene.Still(board))
        private set
    var progress by mutableFloatStateOf(0f)
        private set

    /** Goes up with every match, not all at once. */
    var score by mutableStateOf(score)
        private set

    fun rest(board: GemBoard, score: Int) {
        scene = GemScene.Still(board)
        this.score = score
    }

    suspend fun play(motion: GemMotion, board: GemBoard, feel: (GemFeel) -> Unit) = when (motion) {
        is GemMotion.Refusal -> {
            val back = board.toMutableList().also {
                it[motion.move.first] = board[motion.move.second]
                it[motion.move.second] = board[motion.move.first]
            }
            run(GemScene.Swap(board, motion.move), SWAP_MS)
            feel(GemFeel.REFUSED)
            run(GemScene.Swap(back, motion.move), SWAP_MS)
        }
        is GemMotion.Turn -> {
            score = motion.scoreBefore
            run(GemScene.Swap(motion.before, motion.move), SWAP_MS)
            var current = motion.turn.swapped
            motion.turn.steps.forEachIndexed { index, step ->
                feel(if (index == 0) GemFeel.MATCH else GemFeel.CASCADE)
                score += step.points
                run(GemScene.Clear(current, step, index + 1), CLEAR_MS, LinearEasing)
                val fall = sqrt(step.falls.max().toFloat() / SIZE)
                run(GemScene.Fall(step, index + 1), (LONGEST_FALL_MS * fall).toInt(), LinearEasing)
                current = step.board
            }
            motion.turn.reshuffled?.let {
                run(GemScene.Shuffle(current, isDealing = false), SHUFFLE_MS)
                run(GemScene.Shuffle(it, isDealing = true), SHUFFLE_MS)
            }
        }
    }

    /** With animations turned off on the phone, this goes to the end at once. */
    private suspend fun run(next: GemScene, millis: Int, easing: Easing = FastOutSlowInEasing) {
        // The scene never shows with the end of the one before it.
        progress = 0f
        scene = next
        animate(0f, 1f, animationSpec = tween(millis, easing = easing)) { value, _ -> progress = value }
    }
}

/** What the phone's vibration tells. */
internal enum class GemFeel {
    MATCH, CASCADE, REFUSED;

    val constant: Int
        get() = when (this) {
            MATCH -> HapticFeedbackConstants.CLOCK_TICK
            CASCADE -> HapticFeedbackConstants.CONTEXT_CLICK
            REFUSED -> if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.VIRTUAL_KEY
        }
}

/** The 8 by 8 gems, as large as [modifier] lets them be. Swipe a gem, or tap two neighbors, to swap them. */
@Composable
internal fun GemBlitzGrid(
    content: GemBlitzContent.Board,
    animator: GemAnimator,
    onSwap: (GemMove) -> Unit,
    onShown: (GemMotion) -> Unit,
    modifier: Modifier = Modifier,
) {
    val view = LocalView.current
    val motion = content.motion
    // Again from the start when the phone was turned halfway.
    LaunchedEffect(motion, content.board) {
        if (motion != null) {
            animator.play(motion, content.board) { view.performHapticFeedback(it.constant) }
            animator.rest(content.board, content.score)
            onShown(motion)
        } else {
            animator.rest(content.board, content.score)
        }
    }

    var selected by remember { mutableStateOf<Int?>(null) }
    val swap by rememberUpdatedState { one: Int, other: Int ->
        selected = null
        GemMove.between(one, other)?.takeIf { content.canMove }?.let(onSwap)
    }
    val tap by rememberUpdatedState { cell: Int ->
        val first = selected
        when {
            !content.canMove -> Unit
            first == null -> selected = cell
            first == cell -> selected = null
            GemMove.between(first, cell) != null -> swap(first, cell)
            else -> selected = cell
        }
    }

    val measurer = rememberTextMeasurer()
    val scheme = MaterialTheme.colorScheme
    // Gems and squares have a left and a right that matter, whatever the language.
    LeftToRight {
        Box(
            modifier
                // The sides are where a swipe would otherwise go back.
                .systemGestureExclusion()
                .pointerInput(Unit) { gemGestures(onTap = { tap(it) }, onSwipe = { cell, other -> swap(cell, other) }) }
                .drawWithCache {
                    val cell = size.width / SIZE
                    val painter = GemPainter(cell)
                    val popup = TextStyle(
                        color = Color.White,
                        fontSize = (cell * 0.5f).toSp(),
                        fontWeight = FontWeight.Black,
                        shadow = Shadow(Color.Black, Offset(0f, cell * 0.03f), cell * 0.12f),
                    )
                    onDrawBehind {
                        squares(cell, scheme.surfaceContainerHigh, scheme.surfaceContainer)
                        selected?.let { marked(it, cell, scheme.primary) }
                        // New gems come from above the board, behind its edge.
                        clipRect { scene(painter, animator.scene, animator.progress, cell) }
                        popupOf(animator.scene, animator.progress)?.let { (text, place, alpha) ->
                            val layout = measurer.measure(text, popup, softWrap = false)
                            val left = (place.x * cell - layout.size.width / 2f)
                                .coerceIn(0f, (size.width - layout.size.width).coerceAtLeast(0f))
                            val top = (place.y * cell - layout.size.height / 2f).coerceAtLeast(0f)
                            drawText(layout, topLeft = Offset(left, top), alpha = alpha)
                        }
                    }
                },
        ) { GemSemantics(content, selected) { tap(it) } }
    }
}

/** What TalkBack finds on the board. It does the same as a tap, without taking touches from the board. */
@Composable
private fun GemSemantics(content: GemBlitzContent.Board, selected: Int?, onTap: (Int) -> Unit) = Column(Modifier.fillMaxSize()) {
    repeat(SIZE) { row ->
        Row(Modifier.weight(1f).fillMaxWidth()) {
            repeat(SIZE) { column ->
                val cell = row * SIZE + column
                Box(
                    Modifier.weight(1f).fillMaxSize().semantics {
                        contentDescription = "${content.board[cell].spoken}, row ${row + 1}, column ${column + 1}"
                        this.selected = selected == cell
                        if (!content.canMove) disabled()
                        onClick(if (selected == null) "Choose" else "Swap") {
                            onTap(cell)
                            true
                        }
                    },
                )
            }
        }
    }
}

/** A swipe counts as soon as it is clear which way it goes, not only when the finger is lifted. */
private suspend fun PointerInputScope.gemGestures(onTap: (Int) -> Unit, onSwipe: (Int, Int) -> Unit) = awaitEachGesture {
    val down = awaitFirstDown()
    down.consume()
    val cell = size.width.toFloat() / SIZE
    val column = (down.position.x / cell).toInt().coerceIn(0, SIZE - 1)
    val row = (down.position.y / cell).toInt().coerceIn(0, SIZE - 1)
    var moved = Offset.Zero
    while (true) {
        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: return@awaitEachGesture
        if (!change.pressed) {
            change.consume()
            if (moved.getDistance() < viewConfiguration.touchSlop) onTap(row * SIZE + column)
            return@awaitEachGesture
        }
        moved += change.positionChange()
        change.consume()
        neighborTowards(row, column, moved, threshold = maxOf(cell * 0.3f, viewConfiguration.touchSlop))?.let { other ->
            onSwipe(row * SIZE + column, other)
            // The rest of this swipe does nothing.
            do {
                val rest = awaitPointerEvent().changes
                rest.forEach { it.consume() }
            } while (rest.any { it.pressed })
            return@awaitEachGesture
        }
    }
}

/** The cell a swipe goes to; null while it is too short, or when it goes off the board. */
internal fun neighborTowards(row: Int, column: Int, moved: Offset, threshold: Float): Int? {
    if (maxOf(abs(moved.x), abs(moved.y)) < threshold) return null
    val isSideways = abs(moved.x) > abs(moved.y)
    val otherRow = if (isSideways) row else row + if (moved.y > 0) 1 else -1
    val otherColumn = if (isSideways) column + if (moved.x > 0) 1 else -1 else column
    return (otherRow * SIZE + otherColumn).takeIf { otherRow in 0 until SIZE && otherColumn in 0 until SIZE }
}

// Drawing

private fun center(cell: Int, size: Float) = Offset((cell % SIZE + 0.5f) * size, (cell / SIZE + 0.5f) * size)

private fun DrawScope.square(cell: Int, size: Float, color: Color, alpha: Float = 1f, inset: Float = 0.03f) = drawRoundRect(
    color,
    topLeft = Offset((cell % SIZE + inset) * size, (cell / SIZE + inset) * size),
    size = Size(size * (1 - 2 * inset), size * (1 - 2 * inset)),
    cornerRadius = CornerRadius(size * 0.16f),
    alpha = alpha,
)

private fun DrawScope.squares(size: Float, one: Color, other: Color) =
    repeat(SIZE * SIZE) { cell -> square(cell, size, if ((cell / SIZE + cell % SIZE) % 2 == 0) one else other) }

private fun DrawScope.marked(cell: Int, size: Float, color: Color) {
    square(cell, size, color, alpha = 0.3f)
    drawRoundRect(
        color,
        topLeft = Offset((cell % SIZE + 0.04f) * size, (cell / SIZE + 0.04f) * size),
        size = Size(size * 0.92f, size * 0.92f),
        cornerRadius = CornerRadius(size * 0.16f),
        style = Stroke(size * 0.06f),
    )
}

private fun DrawScope.scene(painter: GemPainter, scene: GemScene, progress: Float, cell: Float) = with(painter) {
    when (scene) {
        is GemScene.Still -> scene.board.forEachIndexed { index, gem -> gem(gem, center(index, cell)) }
        is GemScene.Swap -> {
            val (first, second) = scene.move
            scene.board.forEachIndexed { index, gem ->
                if (index != first && index != second) gem(gem, center(index, cell))
            }
            val way = center(second, cell) - center(first, cell)
            gem(scene.board[second], center(second, cell) - way * progress)
            gem(scene.board[first], center(first, cell) + way * progress)
        }
        is GemScene.Clear -> {
            blasts(scene, progress, cell)
            scene.board.forEachIndexed { index, gem ->
                val special = scene.step.specials[index]
                val place = center(index, cell)
                when {
                    index !in scene.step.cleared -> gem(gem, place)
                    // The match comes together in the new gem.
                    special != null -> gem(special, place, scale = 0.6f + 0.4f * progress + 0.25f * hump(progress))
                    else -> gem(gem, place, scale = (1f + 0.5f * progress) * (1f - progress * progress), alpha = 1f - progress * progress)
                }
            }
        }
        is GemScene.Fall -> {
            val highest = scene.step.falls.max()
            scene.step.board.forEachIndexed { index, gem ->
                // Everything falls equally fast, so the shortest falls land first.
                val left = (scene.step.falls[index] - highest * progress * progress).coerceAtLeast(0f)
                gem(gem, center(index, cell) - Offset(0f, left * cell))
            }
        }
        is GemScene.Shuffle -> scene.board.forEachIndexed { index, gem ->
            gem(gem, center(index, cell), scale = if (scene.isDealing) progress else 1f - progress)
        }
    }
}

/** 0, up to 1 halfway, and back. */
private fun hump(progress: Float) = 4 * progress * (1 - progress)

/** Shows on light and dark squares. */
private val BlastColor = Color(0xFFFFB300)

/** Light along the row, column or square that a special gem clears. */
private fun DrawScope.blasts(scene: GemScene.Clear, progress: Float, cell: Float) {
    val alpha = 0.7f * (1f - progress)
    for (index in scene.step.cleared) {
        val (x, y) = center(index, cell)
        // From the gem outwards.
        val reach = size.width * progress
        when (scene.board[index].action) {
            GemAction.PLAIN -> Unit
            GemAction.CLEARS_ROW ->
                drawRect(BlastColor, Offset(x - reach, y - cell * 0.2f), Size(reach * 2, cell * 0.4f), alpha)
            GemAction.CLEARS_COLUMN ->
                drawRect(BlastColor, Offset(x - cell * 0.2f, y - reach), Size(cell * 0.4f, reach * 2), alpha)
            GemAction.BOMB -> drawCircle(BlastColor, cell * 1.6f * progress, Offset(x, y), alpha)
            GemAction.COLOR_BOMB -> drawCircle(BlastColor, size.width * progress, Offset(x, y), alpha * 0.6f)
        }
    }
}

/** "+180" in the middle of what was cleared, rising while the next gems fall. In cells from the top left. */
internal data class GemPopup(val text: String, val place: Offset, val alpha: Float)

internal fun popupOf(scene: GemScene, progress: Float): GemPopup? {
    val (step, cascade) = when (scene) {
        is GemScene.Clear -> scene.step to scene.cascade
        is GemScene.Fall -> scene.step to scene.cascade
        else -> return null
    }
    val middle = Offset(
        step.cleared.map { it % SIZE + 0.5f }.average().toFloat(),
        step.cleared.map { it / SIZE + 0.5f }.average().toFloat(),
    )
    val isFalling = scene is GemScene.Fall
    val risen = (if (isFalling) 0.5f + 0.5f * progress else 0.5f * progress)
    return GemPopup(
        text = "+${GemBlitz.number(step.points)}" + if (cascade > 1) "  ×$cascade" else "",
        place = middle - Offset(0f, 0.6f * risen),
        alpha = if (isFalling) 1f - progress * progress else 1f,
    )
}

/** One gem that stands still, in the explanation. */
@Composable
internal fun GemPicture(gem: Gem, modifier: Modifier = Modifier) = Box(
    modifier.drawWithCache {
        val painter = GemPainter(size.width)
        onDrawBehind { with(painter) { gem(gem, Offset(size.width / 2, size.height / 2)) } }
    },
)
