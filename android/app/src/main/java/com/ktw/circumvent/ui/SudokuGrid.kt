package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.SudokuGame
import com.ktw.circumvent.model.SudokuMini

private val GridShape = RoundedCornerShape(8.dp)

/**
 * The 36 cells, as wide as there is room. The digits that were there from the start are bold, others
 * have the app's color, and wrong ones are red and underlined.
 *
 * @param onSelect Null for a board to look at only.
 */
@Composable
internal fun SudokuGrid(game: SudokuGame, selected: Int?, onSelect: ((Int) -> Unit)?, modifier: Modifier = Modifier) {
    val scheme = MaterialTheme.colorScheme
    LeftToRight {
        Column(
            modifier
                .aspectRatio(1f)
                .clip(GridShape)
                .background(scheme.surface)
                .drawWithContent {
                    drawContent()
                    for (line in 1 until SudokuMini.SIZE) {
                        val at = size.width * line / SudokuMini.SIZE
                        val thin = scheme.outlineVariant to 1.dp.toPx()
                        val thick = scheme.onSurface to 2.dp.toPx()
                        val (down, downWidth) = if (line % SudokuMini.BOX_COLUMNS == 0) thick else thin
                        drawLine(down, Offset(at, 0f), Offset(at, size.height), downWidth)
                        val (across, acrossWidth) = if (line % SudokuMini.BOX_ROWS == 0) thick else thin
                        drawLine(across, Offset(0f, at), Offset(size.width, at), acrossWidth)
                    }
                }
                .border(2.dp, scheme.onSurface, GridShape),
        ) {
            repeat(SudokuMini.SIZE) { row ->
                Row(Modifier.weight(1f).fillMaxWidth()) {
                    repeat(SudokuMini.SIZE) { column ->
                        val cell = row * SudokuMini.SIZE + column
                        SudokuCell(game, cell, selected, onSelect, Modifier.weight(1f).fillMaxHeight())
                    }
                }
            }
        }
    }
}

@Composable
private fun SudokuCell(game: SudokuGame, cell: Int, selected: Int?, onSelect: ((Int) -> Unit)?, modifier: Modifier) {
    val scheme = MaterialTheme.colorScheme
    val digit = game.digits[cell]
    val isSelected = cell == selected
    val fill = when {
        isSelected -> scheme.primaryContainer
        selected == null -> Color.Transparent
        // Where else the digit of the selected cell is.
        digit != 0 && digit == game.digits[selected] -> scheme.primaryContainer.copy(alpha = 0.6f).compositeOver(scheme.surface)
        cell in SudokuMini.peers(selected) -> scheme.surfaceContainerHigh
        else -> Color.Transparent
    }
    val tap = if (onSelect == null) Modifier else Modifier.selectable(isSelected) { onSelect(cell) }
    BoxWithConstraints(
        modifier.background(fill).then(tap).clearAndSetSemantics {
            contentDescription = SudokuTexts.spoken(game, cell)
            if (onSelect != null) {
                this.selected = isSelected
                onClick { onSelect(cell); true }
            }
        },
        contentAlignment = Alignment.Center,
    ) {
        if (digit != 0) {
            val isGiven = game.puzzle[cell] != 0
            val isWrong = game.isWrong(cell)
            CellText(
                digit.toString(),
                size = maxHeight * 0.55f,
                color = when {
                    isWrong -> scheme.error
                    isGiven || isSelected -> scheme.onSurface
                    else -> scheme.primary
                },
                weight = if (isGiven) FontWeight.Bold else FontWeight.Medium,
                // Not only the color says so.
                decoration = if (isWrong) TextDecoration.Underline else null,
            )
        } else if (game.notes[cell].isNotEmpty()) {
            Notes(game.notes[cell], maxHeight * 0.27f)
        }
    }
}

/** Each digit always in the same place. */
@Composable
private fun Notes(notes: Set<Int>, size: Dp) = Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceEvenly) {
    (1..SudokuMini.SIZE).chunked(SudokuMini.BOX_COLUMNS).forEach { digits ->
        Row(Modifier.fillMaxWidth()) {
            digits.forEach { digit ->
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    CellText(if (digit in notes) digit.toString() else "", size, MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

/** As large as the cell allows, whatever text size the phone is set to. */
@Composable
private fun CellText(text: String, size: Dp, color: Color, weight: FontWeight = FontWeight.Normal, decoration: TextDecoration? = null) {
    val fontSize = with(LocalDensity.current) { size.toSp() }
    Text(
        text,
        color = color,
        maxLines = 1,
        style = TextStyle(fontSize = fontSize, lineHeight = fontSize, fontWeight = weight, textAlign = TextAlign.Center, textDecoration = decoration),
    )
}
