package com.ktw.circumvent.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ktw.circumvent.model.Links
import com.ktw.circumvent.model.LinksGroup
import com.ktw.circumvent.model.LinksLevel
import kotlin.math.floor

/** The same in light and dark mode. Black is readable on all of them. */
internal val LinksLevel.color: Color
    get() = when (this) {
        LinksLevel.YELLOW -> Color(0xFFF3D35B)
        LinksLevel.GREEN -> Color(0xFF9BC45C)
        LinksLevel.BLUE -> Color(0xFFA9C1EE)
        LinksLevel.PURPLE -> Color(0xFFC59BDC)
    }

internal val LinksTileGap = 6.dp
private val TileShape = RoundedCornerShape(8.dp)
private val TilePadding = 4.dp

/** Wide words go below this size when there is no other way to fit them. */
private const val LARGEST_WORD_SP = 17f
private const val LINE_HEIGHT = 1.2f

/** A bit more than [LINE_HEIGHT]: some fonts are taller. */
private const val ROOM_PER_LINE = 1.4f

/**
 * Four rows, always: the groups that were found, then the words that are left. Words slide to their new
 * place after shuffling.
 *
 * @param height Of one row.
 */
@Composable
internal fun LinksGrid(board: LinksContent.Board, height: Dp, onToggle: (String) -> Unit, modifier: Modifier = Modifier) {
    // Whole pixels, or the four rows together are a bit higher than the grid, which cuts the last one off.
    val (rowHeight, gap) = with(LocalDensity.current) { floor(height.toPx()).toDp() to LinksTileGap.roundToPx().toDp() }
    val shake = remember { Animatable(0f) }
    var shaken by remember { mutableIntStateOf(board.misses) }
    LaunchedEffect(board.misses) {
        if (board.misses > shaken) for (x in listOf(-8f, 8f, -6f, 6f, -3f, 0f)) shake.animateTo(x, tween(50, easing = LinearEasing))
        shaken = board.misses
    }
    LeftToRight {
        LazyVerticalGrid(
            columns = GridCells.Fixed(Links.GROUP_SIZE),
            modifier = modifier.fillMaxWidth().height(rowHeight * Links.GROUP_COUNT + gap * (Links.GROUP_COUNT - 1)),
            horizontalArrangement = Arrangement.spacedBy(gap),
            verticalArrangement = Arrangement.spacedBy(gap),
            userScrollEnabled = false,
        ) {
            items(board.found, key = { "group ${it.level}" }, span = { GridItemSpan(maxLineSpan) }) { group ->
                GroupBar(group, Modifier.animateItem().height(rowHeight))
            }
            items(board.words, key = { "word $it" }) { word ->
                val isSelected = word in board.selected
                WordTile(
                    word = word,
                    isSelected = isSelected,
                    isEnabled = board.canSelect,
                    onToggle = { onToggle(word) },
                    modifier = Modifier
                        .animateItem()
                        .height(rowHeight)
                        .graphicsLayer { if (isSelected) translationX = shake.value * density },
                )
            }
        }
    }
}

@Composable
private fun WordTile(word: String, isSelected: Boolean, isEnabled: Boolean, onToggle: () -> Unit, modifier: Modifier) {
    val scheme = MaterialTheme.colorScheme
    BoxWithConstraints(
        modifier
            .fillMaxWidth()
            .clip(TileShape)
            .background(if (isSelected) scheme.inverseSurface else scheme.surfaceContainerHighest)
            .toggleable(isSelected, enabled = isEnabled, role = Role.Checkbox, onValueChange = { onToggle() })
            .padding(TilePadding),
        contentAlignment = Alignment.Center,
    ) {
        // As large as the longest part allows, so no word breaks in the middle.
        val measurer = rememberTextMeasurer()
        val density = LocalDensity.current
        val style = TextStyle(fontSize = LARGEST_WORD_SP.sp, fontWeight = FontWeight.SemiBold)
        val widest = remember(word, density) {
            word.split(' ').maxOf { measurer.measure(it, style, softWrap = false, maxLines = 1).size.width }
        }
        // Two lines have to fit as well, also with very large text.
        val lines = if (' ' in word) 2 else 1
        // In pixels, because large text sizes don't grow evenly with the phone's text setting.
        val (size, lineHeight) = with(density) {
            val largest = LARGEST_WORD_SP.sp.toPx()
            val pixels = minOf(largest, largest * 0.98f * constraints.maxWidth / widest, constraints.maxHeight / (ROOM_PER_LINE * lines))
            pixels.toSp() to (pixels * LINE_HEIGHT).toSp()
        }
        Text(
            word,
            color = if (isSelected) scheme.inverseOnSurface else scheme.onSurface,
            fontWeight = FontWeight.SemiBold,
            fontSize = size,
            lineHeight = lineHeight,
            letterSpacing = 0.sp,
            textAlign = TextAlign.Center,
            maxLines = lines,
        )
    }
}

/** A group with its color, name and words, on the board and in the results. */
@Composable
internal fun GroupBar(group: LinksGroup, modifier: Modifier = Modifier) = Column(
    modifier
        .fillMaxWidth()
        .heightIn(min = 44.dp)
        .background(group.level.color, TileShape)
        .padding(horizontal = 10.dp, vertical = 4.dp)
        .clearAndSetSemantics {
            contentDescription = "${group.level.spoken.replaceFirstChar { it.uppercaseChar() }} group, ${group.name}: ${group.words.joinToString()}"
        },
    horizontalAlignment = Alignment.CenterHorizontally,
    verticalArrangement = Arrangement.Center,
) {
    OneLine(group.name, FontWeight.Bold)
    OneLine(group.words.joinToString(), FontWeight.Normal)
}

/** Smaller when it doesn't fit. */
@Composable
private fun OneLine(text: String, weight: FontWeight) = Text(
    text,
    color = Color.Black,
    fontWeight = weight,
    maxLines = 1,
    textAlign = TextAlign.Center,
    autoSize = TextAutoSize.StepBased(minFontSize = 8.sp, maxFontSize = 15.sp, stepSize = 0.5.sp),
)

/** The colors in the explanation. */
@Composable
internal fun LevelDot(level: LinksLevel) = Box(
    Modifier.height(20.dp).fillMaxWidth(0.12f).background(level.color, RoundedCornerShape(5.dp)).clearAndSetSemantics {},
)
