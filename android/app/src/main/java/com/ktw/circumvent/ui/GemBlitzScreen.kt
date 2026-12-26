package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.Gem
import com.ktw.circumvent.model.GemAction
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.GemMove

/** A game of Gem Blitz, opened from its card. Closing it loses nothing: the moves are kept on this phone. */
@Composable
internal fun GemBlitzScreen(
    play: GemBlitzPlay,
    uid: String,
    name: (String) -> String?,
    /** The starter deleted the card, which closes the game for everyone. */
    isCardDeleted: Boolean,
    playAgain: PlayAgain?,
    onClose: () -> Unit,
) {
    BackHandler(onBack = onClose)
    val followed by play.followed.collectAsStateWithLifecycle()
    GemBlitzPage(
        content = if (isCardDeleted) {
            GemBlitzContent.Message(Reason.DELETED.text)
        } else {
            GemBlitzContent.of(play.session, followed, uid, name)
        },
        onClose = onClose,
        onPlay = play::play,
        onSwap = play::swap,
        onShown = play::shown,
        onRetry = play::retry,
        playAgain = playAgain,
    )
}

/** Every state of the game's screen, from plain values. */
@Composable
internal fun GemBlitzPage(
    content: GemBlitzContent,
    onClose: () -> Unit = {},
    onPlay: () -> Unit = {},
    onSwap: (GemMove) -> Unit = {},
    onShown: (GemMotion) -> Unit = {},
    onRetry: () -> Unit = {},
    playAgain: PlayAgain? = null,
) = GameScaffold(GemBlitz.NAME, onClose) {
    when (content) {
        GemBlitzContent.Loading -> LoadingMessage("Loading…")
        is GemBlitzContent.Message -> CenteredMessage(content.text, "")
        is GemBlitzContent.Ready -> ReadyPage(content, onPlay)
        is GemBlitzContent.Board -> BoardPage(content, onSwap, onShown)
        GemBlitzContent.Sending -> LoadingMessage("Sending your score…")
        is GemBlitzContent.SendFailed -> LoadFailedMessage("Your score wasn't sent", content.why, onRetry)
        is GemBlitzContent.Results -> ResultsPage(content, playAgain)
    }
}

@Composable
private fun ReadyPage(ready: GemBlitzContent.Ready, onPlay: () -> Unit) = GamePage(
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
            "Up to ${ChatGame.MAX_PLAYERS} people play the same board. You have ${GemBlitz.MOVES_PER_GAME} moves to score " +
                "as much as you can, and the game stays open for a day. You can close it and go on later.",
        )
        Text("Swipe a gem, or tap two neighbors, to swap them. Three or more of a kind in a line clear.")
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Hint(Gem(4, GemAction.CLEARS_ROW), "Match 4 in a line for a striped gem. It clears a whole row or column.")
            Hint(Gem(0, GemAction.BOMB), "Match an L or a T for a bomb. It clears the gems around it.")
            Hint(Gem.COLOR_BOMB, "Match 5 in a line for a color bomb. Swap it with a gem to clear all of that color.")
        }
        Text("You see everyone's scores once you're done.")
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
private fun Hint(gem: Gem, text: String) = Row(
    horizontalArrangement = Arrangement.spacedBy(12.dp),
    verticalAlignment = Alignment.CenterVertically,
) {
    GemPicture(gem, Modifier.size(40.dp))
    Text(text, Modifier.weight(1f))
}

@Composable
private fun BoardPage(
    board: GemBlitzContent.Board,
    onSwap: (GemMove) -> Unit,
    onShown: (GemMotion) -> Unit,
) = BoxWithConstraints(Modifier.fillMaxSize().padding(12.dp), contentAlignment = Alignment.Center) {
    val animator = remember {
        val turn = board.motion as? GemMotion.Turn
        GemAnimator(turn?.before ?: board.board, turn?.scoreBefore ?: board.score)
    }
    val grid = @Composable { modifier: Modifier -> GemBlitzGrid(board, animator, onSwap, onShown, modifier) }
    // In landscape on a phone the numbers are beside the board.
    if (maxHeight < 480.dp && maxWidth > maxHeight) {
        val side = min(maxHeight, maxWidth - SideWidth - 16.dp)
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
            grid(Modifier.size(side))
            Column(Modifier.width(SideWidth), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Counter("Score", GemBlitz.number(animator.score), Modifier.fillMaxWidth())
                Counter("Moves left", board.movesLeft.toString(), Modifier.fillMaxWidth())
            }
        }
    } else {
        val side = min(min(maxWidth, maxHeight - HeaderHeight * LocalDensity.current.fontScale.coerceAtLeast(1f)), GamePageWidth)
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.width(side), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Counter("Score", GemBlitz.number(animator.score), Modifier.weight(1f))
                Counter("Moves left", board.movesLeft.toString(), Modifier.weight(1f))
            }
            grid(Modifier.size(side))
        }
    }
}

private val SideWidth = 150.dp
private val HeaderHeight = 100.dp

/** @param isAnnounced TalkBack says each change. */
@Composable
internal fun Counter(
    label: String,
    value: String,
    modifier: Modifier,
    valueColor: Color = Color.Unspecified,
    isAnnounced: Boolean = true,
) = Column(
    modifier
        .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(14.dp))
        .padding(horizontal = 14.dp, vertical = 8.dp)
        .clearAndSetSemantics {
            contentDescription = "$label: $value"
            if (isAnnounced) liveRegion = LiveRegionMode.Polite
        },
) {
    Text(label, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
    Text(value, color = valueColor, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, maxLines = 1)
}

@Composable
private fun ResultsPage(results: GemBlitzContent.Results, playAgain: PlayAgain?) = GamePage(playAgainFooter(playAgain)) {
    results.notice?.let { Text(it) }
    val large = MaterialTheme.typography.headlineSmall
    results.own?.let { Text(it, style = large, modifier = Modifier.semantics { heading() }) }
    Text(results.status, style = if (results.own == null) large else MaterialTheme.typography.bodyLarge)
    if (results.scores.isNotEmpty()) {
        Text("Scores", style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
        Box(
            Modifier
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(14.dp))
                .padding(14.dp),
        ) { PlayerScoreList(results.scores, MaterialTheme.colorScheme.onSurface) }
    }
}
