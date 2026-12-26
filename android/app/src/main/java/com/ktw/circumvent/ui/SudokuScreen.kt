package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Backspace
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material3.Button
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.SudokuMini

/** What someone can do on the board. */
internal class SudokuActions(
    val onSelect: (Int) -> Unit = {},
    val onDigit: (Int) -> Unit = {},
    val onNotes: () -> Unit = {},
    val onErase: () -> Unit = {},
    val onUndo: () -> Unit = {},
    val onHint: () -> Unit = {},
)

/** A game of Sudoku Mini, opened from its card. Closing it loses nothing but time: the board stays on this phone. */
@Composable
internal fun SudokuScreen(
    play: SudokuPlay,
    uid: String,
    name: (String) -> String?,
    /** The starter deleted the card, which closes the game for everyone. */
    isCardDeleted: Boolean,
    onClose: () -> Unit,
) {
    BackHandler(onBack = onClose)
    val followed by play.followed.collectAsStateWithLifecycle()
    SudokuPage(
        content = if (isCardDeleted) {
            SudokuContent.Message(Reason.DELETED.text)
        } else {
            SudokuContent.of(play.session, followed, uid, name)
        },
        onClose = onClose,
        onPlay = play::play,
        actions = SudokuActions(play::select, play::enter, play::toggleNotes, play::erase, play::undo, play::hint),
        onRetry = play::retry,
    )
}

/** Every state of the game's screen, from plain values. */
@Composable
internal fun SudokuPage(
    content: SudokuContent,
    onClose: () -> Unit = {},
    onPlay: () -> Unit = {},
    actions: SudokuActions = SudokuActions(),
    onRetry: () -> Unit = {},
) = GameScaffold(SudokuMini.NAME, onClose) {
    when (content) {
        SudokuContent.Loading -> LoadingMessage("Loading…")
        is SudokuContent.Message -> CenteredMessage(content.text, "")
        is SudokuContent.Ready -> ReadyPage(content, onPlay)
        is SudokuContent.Board -> BoardPage(content, actions)
        is SudokuContent.SendFailed -> LoadFailedMessage("Your board wasn't sent, and the time is still running", content.why, onRetry)
        is SudokuContent.Results -> ResultsPage(content)
    }
}

@Composable
private fun ReadyPage(ready: SudokuContent.Ready, onPlay: () -> Unit) = GamePage(
    footer = if (ready.canPlay) {
        {
            Button(onClick = onPlay, enabled = !ready.isJoining, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                Text(if (ready.isJoining) "Starting…" else ready.action)
            }
        }
    } else {
        null
    },
) {
    ready.notice?.let { Text(it) }
    Text(ready.played, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
    if (ready.canPlay) {
        Text(
            "Up to ${ChatGame.MAX_PLAYERS} people get the same Sudoku, and the fastest wins. Fill the board so that every " +
                "row, every column and every box has the digits 1 to ${SudokuMini.SIZE} once.",
        )
        Text(
            "Tap a cell, then a digit. Turn on Notes to pencil in what could go there. Each wrong digit and each " +
                "hint adds ${SudokuMini.PENALTY_SECONDS} seconds to your time.",
        )
        Text(
            "The time starts when you tap Play and doesn't stop, even if you close the game.",
            fontWeight = FontWeight.SemiBold,
        )
        Text("The game stays open for a day. You see everyone's times once you're done.")
    } else {
        Text("This game is full. You can see the results when it ends.")
    }
    ready.problem?.let {
        Text(
            it,
            color = MaterialTheme.colorScheme.error,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
        )
    }
}

@Composable
private fun BoardPage(board: SudokuContent.Board, actions: SudokuActions) =
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val fontScale = LocalDensity.current.fontScale.coerceAtLeast(1f)
        // In landscape on a phone the rest is beside the board. Everything scrolls when it still doesn't fit.
        if (maxHeight < 480.dp && maxWidth > maxHeight) {
            val side = min(maxHeight - PagePadding * 2, maxWidth / 2).coerceAtLeast(SmallestBoard)
            Row(
                Modifier.verticalScroll(rememberScrollState()).padding(PagePadding),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                SudokuGrid(board.game, board.selected, actions.onSelect, Modifier.size(side))
                Column(Modifier.width(SideWidth), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Counters(board)
                    Controls(board, actions)
                }
            }
        } else {
            val room = (maxHeight - PagePadding * 2 - AroundBoard * fontScale).coerceAtLeast(SmallestBoard)
            val width = min(maxWidth - PagePadding * 2, MaxBoard)
            Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(PagePadding),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Counters(board, Modifier.width(width))
                SudokuGrid(board.game, board.selected, actions.onSelect, Modifier.size(min(width, room)))
                Column(Modifier.width(width), verticalArrangement = Arrangement.spacedBy(8.dp)) { Controls(board, actions) }
            }
        }
    }

private val PagePadding = 12.dp
private val SideWidth = 300.dp
private val SmallestBoard = 240.dp
private val MaxBoard = 480.dp

/** The numbers, the message and the buttons, with regular text. */
private val AroundBoard = 268.dp

@Composable
private fun Counters(board: SudokuContent.Board, modifier: Modifier = Modifier) =
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        // Every second would drown out everything else.
        Counter("Time", LinksTexts.time(board.seconds), Modifier.weight(1f), isAnnounced = false)
        Counter(
            "Penalties",
            LinksTexts.time(board.game.penalty),
            Modifier.weight(1f),
            valueColor = if (board.game.penalty > 0) MaterialTheme.colorScheme.error else Color.Unspecified,
            // The message says it.
            isAnnounced = false,
        )
    }

@Composable
private fun Controls(board: SudokuContent.Board, actions: SudokuActions) {
    Box(
        Modifier.fillMaxWidth().heightIn(min = 28.dp).semantics { liveRegion = LiveRegionMode.Polite },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            when {
                board.isSolved -> "Solved!"
                board.message != null -> board.message
                board.selected == null -> "Tap a cell to start"
                else -> ""
            },
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
            color = if (board.message != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface,
        )
    }
    LeftToRight {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (digit in 1..SudokuMini.SIZE) {
                FilledTonalButton(
                    onClick = { actions.onDigit(digit) },
                    // Nothing is left to do with a digit that is in all its places.
                    enabled = board.canEnter && !board.game.isComplete(digit),
                    shape = RoundedCornerShape(10.dp),
                    contentPadding = PaddingValues(0.dp),
                    modifier = Modifier.weight(1f).heightIn(min = 56.dp).semantics {
                        contentDescription = if (board.isNoting) "Note $digit" else digit.toString()
                    },
                ) { Text(digit.toString(), style = MaterialTheme.typography.headlineSmall) }
            }
        }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        val cell = Modifier.weight(1f)
        Tool("Notes", Icons.Outlined.Edit, !board.isSolved, cell, isOn = board.isNoting, onClick = actions.onNotes)
        Tool("Erase", Icons.AutoMirrored.Outlined.Backspace, board.canErase, cell, onClick = actions.onErase)
        Tool("Undo", Icons.AutoMirrored.Outlined.Undo, board.canUndo, cell, onClick = actions.onUndo)
        Tool("Hint", Icons.Outlined.Lightbulb, board.canEnter, cell, onClick = actions.onHint)
    }
}

/** @param isOn Null for a button that doesn't stay on. */
@Composable
private fun Tool(
    label: String,
    icon: ImageVector,
    isEnabled: Boolean,
    modifier: Modifier,
    isOn: Boolean? = null,
    onClick: () -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(10.dp)
    val tap = if (isOn == null) {
        Modifier.clickable(enabled = isEnabled, role = Role.Button, onClick = onClick)
    } else {
        Modifier.toggleable(isOn, enabled = isEnabled, role = Role.Switch, onValueChange = { onClick() })
    }
    Column(
        modifier
            .clip(shape)
            .background(if (isOn == true) scheme.primary else Color.Transparent)
            .then(tap)
            .heightIn(min = 56.dp)
            .padding(vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        val color = if (isOn == true) scheme.onPrimary else scheme.onSurface
        CompositionLocalProvider(LocalContentColor provides if (isEnabled) color else color.copy(alpha = 0.38f)) {
            Icon(icon, contentDescription = null)
            Text(label, style = MaterialTheme.typography.labelLarge, maxLines = 1)
        }
    }
}

@Composable
private fun ResultsPage(results: SudokuContent.Results) = GamePage {
    results.notice?.let { Text(it) }
    val large = MaterialTheme.typography.headlineSmall
    results.own?.let { own ->
        Column {
            Text(own, style = large, modifier = Modifier.semantics { heading() })
            results.ownDetail?.let { Text(it) }
        }
    }
    Text(results.status, style = if (results.own == null) large else MaterialTheme.typography.bodyLarge)
    if (results.scores.isNotEmpty()) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("Times", style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
            Text(
                "With ${SudokuMini.PENALTY_SECONDS} seconds for each mistake and hint",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Box(
            Modifier
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(14.dp))
                .padding(14.dp),
        ) { PlayerScoreList(results.scores, MaterialTheme.colorScheme.onSurface) }
    }
    Text("Solution", style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
    SudokuGrid(results.solution, selected = null, onSelect = null, modifier = Modifier.widthIn(max = 260.dp).fillMaxWidth())
}
