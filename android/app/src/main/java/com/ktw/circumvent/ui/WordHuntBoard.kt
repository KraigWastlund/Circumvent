package com.ktw.circumvent.ui

import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.HuntGrid
import com.ktw.circumvent.model.LetterMark
import com.ktw.circumvent.model.WordHunt
import kotlin.math.ceil

private const val SIZE = WordHunt.GRID_SIZE

/** How far from the middle of a tile a finger still counts, so going diagonally doesn't touch the tiles beside it. */
private const val REACH = 0.4f

/**
 * The tiles of the next word. A swipe enters its word when the finger lifts. Tapping works too: one
 * tile after another, and the last one again to enter the word.
 */
internal class HuntTrace(private val grid: HuntGrid) {
    var path by mutableStateOf(emptyList<Int>())
        private set

    /** What was tapped before this touch. */
    private var tapped = emptyList<Int>()
    private var isSwipe = false

    fun press(tile: Int) {
        tapped = path
        isSwipe = false
        val goesOn = tapped.isNotEmpty() && tile !in tapped && grid.areNeighbors(tapped.last(), tile)
        path = if (goesOn) tapped + tile else listOf(tile)
    }

    /** True when the path changed. */
    fun moveTo(tile: Int): Boolean {
        val next = grid.extended(path, tile)
        if (next == path) return false
        path = next
        isSwipe = true
        return true
    }

    /** The finger lifts. Returns the tiles of a word to enter; null while it is being tapped. */
    fun release(): List<Int>? {
        val entered = when {
            isSwipe -> path
            tapped.isNotEmpty() && path == listOf(tapped.last()) -> tapped
            else -> return null
        }
        cancel()
        return entered
    }

    fun cancel() {
        path = emptyList()
    }

    fun tap(tile: Int): List<Int>? {
        press(tile)
        return release()
    }
}

/** The tile under a finger. Null between tiles; anywhere on the board counts with [isDown]. */
internal fun tileAt(position: Offset, boardSize: Float, isDown: Boolean): Int? {
    val cell = boardSize / SIZE
    val column = (position.x / cell).toInt().coerceIn(0, SIZE - 1)
    val row = (position.y / cell).toInt().coerceIn(0, SIZE - 1)
    val middle = Offset((column + 0.5f) * cell, (row + 0.5f) * cell)
    return (row * SIZE + column).takeIf { isDown || (position - middle).getDistance() <= REACH * cell }
}

/** Every tile a finger went over, also when it was too fast for the screen to see it on each. */
internal fun tilesBetween(from: Offset, to: Offset, boardSize: Float): List<Int> {
    val steps = ceil((to - from).getDistance() / (boardSize / SIZE / 8)).toInt().coerceAtLeast(1)
    return (1..steps).mapNotNull { tileAt(from + (to - from) * (it / steps.toFloat()), boardSize, isDown = false) }
}

/** What a word looks like while the finger is on it. */
@Composable
internal fun huntColors(verdict: HuntVerdict): MarkColors = when (verdict) {
    HuntVerdict.FOUND -> LetterMark.CORRECT.colors
    HuntVerdict.REPEATED -> LetterMark.PRESENT.colors
    HuntVerdict.TOO_SHORT, HuntVerdict.NOT_A_WORD ->
        MarkColors(MaterialTheme.colorScheme.primary, MaterialTheme.colorScheme.onPrimary)
}

/** The 4 by 4 letters, [size] wide. */
@Composable
internal fun WordHuntGrid(board: WordHuntContent.Board, trace: HuntTrace, size: Dp, onEnter: (List<Int>) -> Unit) {
    val view = LocalView.current
    val enter by rememberUpdatedState(onEnter)
    val number = board.attempt?.number
    // Not again when the game is opened again or the phone turned.
    val shown = remember { number }
    LaunchedEffect(number) {
        if (number != shown) board.attempt?.let { view.performHapticFeedback(it.verdict.feel) }
    }
    val path = trace.path
    val colors = huntColors(board.judge(board.grid.spell(path)))
    // The tiles are where they are, whatever the language.
    LeftToRight {
        Column(
            Modifier
                .size(size)
                // The sides are where a swipe would otherwise go back.
                .systemGestureExclusion()
                .pointerInput(trace) {
                    huntGestures(trace, onTile = { view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK) }) { enter(it) }
                }
                .drawWithContent {
                    drawContent()
                    val cell = this.size.width / SIZE
                    val line = Path()
                    trace.path.forEachIndexed { index, tile ->
                        val x = (tile % SIZE + 0.5f) * cell
                        val y = (tile / SIZE + 0.5f) * cell
                        if (index == 0) line.moveTo(x, y) else line.lineTo(x, y)
                    }
                    drawPath(
                        line,
                        Color.White.copy(alpha = 0.45f),
                        style = Stroke(cell * 0.12f, cap = StrokeCap.Round, join = StrokeJoin.Round),
                    )
                },
        ) {
            repeat(SIZE) { row ->
                Row(Modifier.weight(1f).fillMaxWidth()) {
                    repeat(SIZE) { column ->
                        val tile = row * SIZE + column
                        Tile(
                            letters = board.grid.tiles[tile],
                            place = "row ${row + 1}, column ${column + 1}",
                            colors = colors.takeIf { tile in path },
                            size = size / SIZE,
                            onTap = { trace.tap(tile)?.let(enter) },
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }
    }
}

/** @param colors While it is part of the word. */
@Composable
private fun Tile(letters: String, place: String, colors: MarkColors?, size: Dp, onTap: () -> Unit, modifier: Modifier) = Box(
    modifier
        .fillMaxSize()
        .padding(size * 0.05f)
        .background(colors?.fill ?: MaterialTheme.colorScheme.surfaceContainerHighest, RoundedCornerShape(size * 0.16f))
        // The same as a tap, for TalkBack. Touches go to the whole board.
        .clearAndSetSemantics {
            contentDescription = "${letters.uppercase()}, $place"
            selected = colors != null
            onClick("Add letter, or enter the word") {
                onTap()
                true
            }
        },
    contentAlignment = Alignment.Center,
) {
    Text(
        letters.replaceFirstChar(Char::uppercaseChar),
        color = colors?.letter ?: MaterialTheme.colorScheme.onSurface,
        // As large as the tile lets it be, whatever the font size of the phone.
        fontSize = with(LocalDensity.current) { (size * 0.46f).coerceAtLeast(1.dp).toSp() },
        fontWeight = FontWeight.Bold,
        maxLines = 1,
        softWrap = false,
    )
}

private suspend fun PointerInputScope.huntGestures(
    trace: HuntTrace,
    onTile: () -> Unit,
    onEnter: (List<Int>) -> Unit,
) = awaitEachGesture {
    val down = awaitFirstDown()
    down.consume()
    val board = size.width.toFloat()
    trace.press(tileAt(down.position, board, isDown = true) ?: return@awaitEachGesture)
    onTile()
    var last = down.position
    while (true) {
        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id }
        if (change == null) {
            trace.cancel()
            return@awaitEachGesture
        }
        val isCanceled = !change.pressed && change.isConsumed
        change.consume()
        if (isCanceled) {
            trace.cancel()
            return@awaitEachGesture
        }
        (change.historical.map { it.position } + change.position).forEach { position ->
            tilesBetween(last, position, board).forEach { if (trace.moveTo(it)) onTile() }
            last = position
        }
        if (!change.pressed) {
            trace.release()?.let(onEnter)
            return@awaitEachGesture
        }
    }
}

/** What the phone's vibration tells about a word. */
private val HuntVerdict.feel: Int
    get() = when {
        Build.VERSION.SDK_INT < 30 -> HapticFeedbackConstants.VIRTUAL_KEY
        this == HuntVerdict.FOUND -> HapticFeedbackConstants.CONFIRM
        else -> HapticFeedbackConstants.REJECT
    }
