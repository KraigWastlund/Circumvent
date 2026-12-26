package com.ktw.circumvent.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material.icons.outlined.Abc
import androidx.compose.material.icons.outlined.Diamond
import androidx.compose.material.icons.outlined.Draw
import androidx.compose.material.icons.outlined.Grid4x4
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.LocalFireDepartment
import androidx.compose.material.icons.outlined.Pin
import androidx.compose.material.icons.outlined.Quiz
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.GameKind

/** What a game's card in the thread shows and does. */
class GameCardInfo(val kind: GameKind, val state: GameCardState, val onOpen: () -> Unit)

/** A game inside a message: how it's going, and a button to play or see the results. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun GameCard(info: GameCardInfo, colors: BubbleColors, onLongPress: () -> Unit) {
    val state = info.state
    val shape = RoundedCornerShape(18.dp)
    Column(
        Modifier
            .widthIn(max = 280.dp)
            .clip(shape)
            .background(colors.fill)
            // The button does the same, so the card itself has no tap of its own for TalkBack.
            .combinedClickable(
                onLongClickLabel = "Message options",
                onLongClick = onLongPress,
                onClick = { if (state.action != null) info.onOpen() },
            )
            .animateContentSize()
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(info.kind.icon, contentDescription = null, tint = colors.text)
                Text(
                    info.kind.title,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.text,
                )
            }
            Text(state.status, style = MaterialTheme.typography.bodyMedium, color = colors.text)
        }
        if (state.scores.isNotEmpty()) PlayerScoreList(state.scores, colors.text)
        state.action?.let { action ->
            Box(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .clip(CircleShape)
                    .background(colors.text.copy(alpha = 0.18f))
                    // The long press too: the button would otherwise swallow it.
                    .combinedClickable(role = Role.Button, onLongClick = onLongPress, onClick = { info.onOpen() })
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    action,
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.text,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

/** Also in the + menu. */
internal val GameKind.icon: ImageVector
    get() = when (this) {
        GameKind.WordGuessGame -> Icons.Outlined.Abc
        is GameKind.TriviaGame -> Icons.Outlined.Quiz
        GameKind.GemBlitzGame -> Icons.Outlined.Diamond
        GameKind.WordHuntGame -> Icons.Outlined.GridView
        GameKind.LinksGame -> Icons.Outlined.Link
        GameKind.SprintGame -> Icons.Outlined.Grid4x4
        GameKind.SudokuGame -> Icons.Outlined.Pin
        GameKind.WordBombGame -> Icons.Outlined.LocalFireDepartment
        GameKind.QuickDrawGame -> Icons.Outlined.Draw
    }

/** Names with "3/6" or "8", best first, with a trophy for the winners, and with [showPatterns] their colors in Word Guess and Links. */
@Composable
internal fun PlayerScoreList(scores: List<PlayerScore>, color: Color, showPatterns: Boolean = false) =
    Column(verticalArrangement = Arrangement.spacedBy(if (showPatterns) 14.dp else 6.dp)) {
        scores.forEach { player ->
            Column(
                Modifier.clearAndSetSemantics { contentDescription = player.spoken },
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    val weight = if (player.isWinner) FontWeight.SemiBold else FontWeight.Normal
                    val style = MaterialTheme.typography.bodyMedium
                    Column(Modifier.weight(1f)) {
                        Text(player.name, style = style, fontWeight = weight, color = color)
                        player.detail?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = color) }
                    }
                    if (player.isWinner) {
                        Icon(Icons.Filled.EmojiEvents, contentDescription = null, tint = color, modifier = Modifier.size(16.dp))
                    }
                    (player as? SprintScore)?.topTile?.let { TileBadge(it) }
                    Text(player.points, style = style, fontWeight = weight, color = color)
                }
                if (showPatterns) {
                    when (player) {
                        is WordGuessScore -> PatternTiles(player.pattern) { it.colors.fill }
                        is LinksScore -> PatternTiles(player.pattern) { it.color }
                        else -> Unit
                    }
                }
            }
        }
    }
