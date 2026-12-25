package com.ktw.circumvent.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Backspace
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import com.ktw.circumvent.model.JudgedGuess
import com.ktw.circumvent.model.LetterMark
import com.ktw.circumvent.model.WordGuess
import kotlinx.coroutines.delay

/** Tile and key colors, the same in light and dark mode. The letters are readable on all of them. */
internal data class MarkColors(val fill: Color, val letter: Color)

internal val LetterMark.colors: MarkColors
    get() = when (this) {
        LetterMark.CORRECT -> MarkColors(Color(0xFF3B7D3E), Color.White)
        LetterMark.PRESENT -> MarkColors(Color(0xFFE3B93C), Color.Black)
        LetterMark.ABSENT -> MarkColors(Color(0xFF5E6066), Color.White)
    }

private val TileGap = 6.dp
private val MaxTile = 64.dp

/** One tile turning over, and how much later than the one before it. */
private const val FLIP_MS = 420
private const val FLIP_STAGGER_MS = 220

/** Until a judged guess shows all its colors. */
internal const val REVEAL_MS = FLIP_MS + FLIP_STAGGER_MS * (WordGuess.WORD_LENGTH - 1L)

/**
 * The 6 rows of 5 tiles, as large as fits. Guesses that arrive while it is on screen turn over
 * letter by letter; those that were there already just show.
 *
 * @param typed The letters of the next guess.
 * @param refusals Goes up each time a guess isn't accepted, which shakes its row.
 */
@Composable
internal fun WordGuessGrid(
    guesses: List<JudgedGuess>,
    typed: String,
    refusals: Int,
    modifier: Modifier = Modifier,
) = BoxWithConstraints(modifier, contentAlignment = Alignment.Center) {
    val columns = WordGuess.WORD_LENGTH
    val rows = WordGuess.MAX_GUESSES
    val tile = min(
        min((maxWidth - TileGap * (columns - 1)) / columns, (maxHeight - TileGap * (rows - 1)) / rows),
        MaxTile,
    ).coerceAtLeast(24.dp)
    val shownAtStart = remember { guesses.size }
    LeftToRight {
        Column(verticalArrangement = Arrangement.spacedBy(TileGap)) {
            repeat(rows) { row ->
                val guess = guesses.getOrNull(row)
                val isNext = row == guesses.size
                GuessRow(
                    number = row + 1,
                    guess = guess,
                    typed = if (isNext) typed else "",
                    tile = tile,
                    flips = row >= shownAtStart,
                    refusals = if (isNext) refusals else 0,
                )
            }
        }
    }
}

@Composable
private fun GuessRow(number: Int, guess: JudgedGuess?, typed: String, tile: Dp, flips: Boolean, refusals: Int) {
    val shake = remember { Animatable(0f) }
    var shaken by remember { mutableIntStateOf(refusals) }
    LaunchedEffect(refusals) {
        if (refusals > shaken) for (x in listOf(-8f, 8f, -6f, 6f, -3f, 0f)) shake.animateTo(x, tween(50, easing = LinearEasing))
        shaken = refusals
    }
    Row(
        Modifier
            .graphicsLayer { translationX = shake.value * density }
            .guessSemantics(number, guess, typed),
        horizontalArrangement = Arrangement.spacedBy(TileGap),
    ) {
        repeat(WordGuess.WORD_LENGTH) { column ->
            LetterTile(
                letter = guess?.word?.getOrNull(column) ?: typed.getOrNull(column),
                mark = guess?.marks?.getOrNull(column),
                size = tile,
                flipDelayMs = if (flips) column * FLIP_STAGGER_MS else null,
            )
        }
    }
}

/** What TalkBack says about a row of tiles. */
internal fun Modifier.guessSemantics(number: Int, guess: JudgedGuess?, typed: String = ""): Modifier =
    clearAndSetSemantics {
        contentDescription = when {
            guess != null -> "Guess $number: ${guess.spoken}"
            typed.isNotEmpty() -> "Guess $number: ${typed.toList().joinToString(" ")}"
            else -> "Guess $number, empty"
        }
    }

/** A judged letter in the results and the explanation. */
@Composable
internal fun SmallTile(letter: Char, mark: LetterMark) = Box(
    Modifier.size(36.dp).background(mark.colors.fill, RoundedCornerShape(5.dp)).clearAndSetSemantics {},
    contentAlignment = Alignment.Center,
) { KeyText(letter.toString(), mark.colors.letter, 19.dp) }

/** @param flipDelayMs Null shows a mark at once. */
@Composable
private fun LetterTile(letter: Char?, mark: LetterMark?, size: Dp, flipDelayMs: Int?) {
    val turn = remember { Animatable(0f) }
    val pop = remember { Animatable(1f) }
    var shown by remember { mutableStateOf(mark.takeIf { flipDelayMs == null }) }
    LaunchedEffect(mark) {
        if (mark == null || flipDelayMs == null || !animationsAreOn()) {
            shown = mark
            return@LaunchedEffect
        }
        delay(flipDelayMs.toLong())
        turn.animateTo(90f, tween(FLIP_MS / 2, easing = LinearEasing))
        shown = mark
        turn.snapTo(-90f)
        turn.animateTo(0f, tween(FLIP_MS / 2, easing = LinearEasing))
    }
    LaunchedEffect(letter) {
        if (letter != null && mark == null) {
            pop.snapTo(1.12f)
            pop.animateTo(1f, tween(120))
        } else {
            pop.snapTo(1f)
        }
    }
    val shape = RoundedCornerShape(6.dp)
    val scheme = MaterialTheme.colorScheme
    val colors = shown?.colors
    Box(
        Modifier
            .size(size)
            .graphicsLayer {
                rotationX = turn.value
                scaleX = pop.value
                scaleY = pop.value
            }
            .then(
                if (colors != null) {
                    Modifier.background(colors.fill, shape)
                } else {
                    Modifier.border(2.dp, if (letter == null) scheme.outlineVariant else scheme.outline, shape)
                },
            ),
        contentAlignment = Alignment.Center,
    ) {
        if (letter != null) {
            Text(
                letter.toString(),
                color = colors?.letter ?: scheme.onBackground,
                fontWeight = FontWeight.Bold,
                // By the tile, not the phone's text size, which would cut the letters off.
                fontSize = with(LocalDensity.current) { (size * 0.52f).toSp() },
                lineHeight = with(LocalDensity.current) { (size * 0.6f).toSp() },
            )
        }
    }
}

private val KeyGap = 5.dp
private val KeyHeight = 52.dp

/** The letters in their usual places, with Backspace at the bottom left and Enter at the bottom right. Letters are colored by [marks]. */
@Composable
internal fun WordGuessKeyboard(
    marks: Map<Char, LetterMark>,
    isEnabled: Boolean,
    onLetter: (Char) -> Unit,
    onEnter: () -> Unit,
    onBackspace: () -> Unit,
    modifier: Modifier = Modifier,
    keyHeight: Dp = KeyHeight,
) = LeftToRight {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(KeyGap)) {
        WordGuess.KEY_ROWS.forEachIndexed { index, letters ->
            val isLast = index == WordGuess.KEY_ROWS.lastIndex
            Row(Modifier.fillMaxWidth().height(keyHeight), horizontalArrangement = Arrangement.spacedBy(KeyGap)) {
                // Half a key in from the sides, as on every keyboard.
                if (index == 1) Box(Modifier.weight(0.5f))
                if (isLast) {
                    Key("Delete letter", null, isEnabled, onBackspace, Modifier.weight(1.6f)) { color ->
                        Icon(Icons.AutoMirrored.Outlined.Backspace, contentDescription = null, tint = color)
                    }
                }
                letters.forEach { letter ->
                    Key(letter.toString(), marks[letter], isEnabled, { onLetter(letter) }, Modifier.weight(1f)) { color ->
                        KeyText(letter.toString(), color, 19.dp)
                    }
                }
                if (isLast) {
                    Key("Enter", null, isEnabled, onEnter, Modifier.weight(1.6f)) { color -> KeyText("Enter", color, 13.dp) }
                }
                if (index == 1) Box(Modifier.weight(0.5f))
            }
        }
    }
}

@Composable
private fun Key(
    label: String,
    mark: LetterMark?,
    isEnabled: Boolean,
    onClick: () -> Unit,
    modifier: Modifier,
    content: @Composable (Color) -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val colors = mark?.colors ?: MarkColors(scheme.surfaceContainerHighest, scheme.onSurface)
    Box(
        modifier
            .fillMaxHeight()
            .clip(RoundedCornerShape(6.dp))
            .background(colors.fill)
            .clickable(enabled = isEnabled, role = Role.Button, onClick = onClick)
            .semantics {
                contentDescription = label
                mark?.let { stateDescription = it.spoken }
            },
        contentAlignment = Alignment.Center,
    ) { content(colors.letter) }
}

/** [size] doesn't follow the phone's text size: the keys can't get wider. */
@Composable
private fun KeyText(text: String, color: Color, size: Dp) = Text(
    text,
    color = color,
    fontWeight = FontWeight.SemiBold,
    fontSize = with(LocalDensity.current) { size.toSp() },
    maxLines = 1,
    softWrap = false,
    modifier = Modifier.clearAndSetSemantics {},
)

/** The words are English, so the board and keys keep their order in right-to-left languages too. */
@Composable
internal fun LeftToRight(content: @Composable () -> Unit) =
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr, content = content)
