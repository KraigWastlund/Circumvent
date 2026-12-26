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
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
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
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.Slide
import com.ktw.circumvent.model.Sprint2048

/** A game of 2048 Sprint, opened from its card. Closing it doesn't stop the time. */
@Composable
internal fun Sprint2048Screen(
    play: Sprint2048Play,
    uid: String,
    name: (String) -> String?,
    /** The starter deleted the card, which closes the game for everyone. */
    isCardDeleted: Boolean,
    playAgain: PlayAgain?,
    onClose: () -> Unit,
) {
    BackHandler(onBack = onClose)
    val followed by play.followed.collectAsStateWithLifecycle()
    Sprint2048Page(
        content = if (isCardDeleted) {
            SprintContent.Message(Reason.DELETED.text)
        } else {
            SprintContent.of(play.session, followed, uid, name)
        },
        onClose = onClose,
        onPlay = play::play,
        onSlide = play::slide,
        onRetry = play::retry,
        playAgain = playAgain,
    )
}

/** Every state of the game's screen, from plain values. */
@Composable
internal fun Sprint2048Page(
    content: SprintContent,
    onClose: () -> Unit = {},
    onPlay: () -> Unit = {},
    onSlide: (Slide) -> Unit = {},
    onRetry: () -> Unit = {},
    playAgain: PlayAgain? = null,
) = GameScaffold(Sprint2048.NAME, onClose) {
    when (content) {
        SprintContent.Loading -> LoadingMessage("Loading…")
        is SprintContent.Message -> CenteredMessage(content.text, "")
        is SprintContent.Ready -> ReadyPage(content, onPlay)
        is SprintContent.Board -> BoardPage(content, onSlide)
        SprintContent.Sending -> LoadingMessage("Sending your score…")
        is SprintContent.SendFailed -> LoadFailedMessage("Your score wasn't sent", content.why, onRetry)
        is SprintContent.Results -> ResultsPage(content, playAgain)
    }
}

@Composable
private fun ReadyPage(ready: SprintContent.Ready, onPlay: () -> Unit) = GamePage(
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
            "Up to ${ChatGame.MAX_PLAYERS} people play the same board, with the same new tiles. You have " +
                "${Sprint2048.MINUTES} minutes to score as much as you can, and the game stays open for a day.",
        )
        Text(
            "Swipe up, down, left or right to slide all tiles. Two tiles with the same number become one, " +
                "and you score its number. It's over early when no move is left.",
        )
        Text(
            "The time starts when you tap Play and doesn't stop, even if you close the game.",
            fontWeight = FontWeight.SemiBold,
        )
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

/** A swipe counts anywhere on the page, so the hand doesn't have to cover the tiles. */
@Composable
private fun BoardPage(board: SprintContent.Board, onSlide: (Slide) -> Unit) {
    val slide by rememberUpdatedState(onSlide)
    BoxWithConstraints(
        Modifier.fillMaxSize().pointerInput(Unit) { sprintGestures { slide(it) } }.padding(12.dp),
        contentAlignment = Alignment.Center,
    ) {
        // In landscape on a phone the numbers are beside the board.
        if (maxHeight < 480.dp && maxWidth > maxHeight) {
            val side = min(maxHeight, maxWidth - SideWidth - 16.dp)
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                SprintGrid(board, onSlide, Modifier.size(side))
                Column(Modifier.width(SideWidth), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    TimeCounter(board, Modifier.fillMaxWidth())
                    ScoreCounter(board, Modifier.fillMaxWidth())
                    Hint(board)
                }
            }
        } else {
            val room = maxHeight - AroundBoard * LocalDensity.current.fontScale.coerceAtLeast(1f)
            val width = min(maxWidth, MaxBoard)
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.width(width), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    TimeCounter(board, Modifier.weight(1f))
                    ScoreCounter(board, Modifier.weight(1f))
                }
                SprintGrid(board, onSlide, Modifier.size(min(width, room)))
                Hint(board)
            }
        }
    }
}

private val SideWidth = 170.dp
private val MaxBoard = 480.dp

/** The numbers above the board and the line below it, with regular text. */
private val AroundBoard = 150.dp
private const val HURRY_SECONDS = 10

@Composable
private fun TimeCounter(board: SprintContent.Board, modifier: Modifier) = Counter(
    "Time",
    WordHuntTexts.time(board.secondsLeft),
    modifier,
    valueColor = if (board.secondsLeft <= HURRY_SECONDS) MaterialTheme.colorScheme.error else Color.Unspecified,
    // Every second would drown out everything else.
    isAnnounced = board.secondsLeft == 60 || board.secondsLeft == 30 || board.secondsLeft == HURRY_SECONDS,
)

@Composable
private fun ScoreCounter(board: SprintContent.Board, modifier: Modifier) =
    Counter("Score", GemBlitz.number(board.score), modifier, isAnnounced = false)

@Composable
private fun Hint(board: SprintContent.Board) = Text(
    if (board.isStuck) "No moves left!" else "Swipe to slide the tiles",
    style = MaterialTheme.typography.titleMedium,
    fontWeight = if (board.isStuck) FontWeight.Bold else FontWeight.Normal,
    color = if (board.isStuck) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
    textAlign = TextAlign.Center,
    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
)

@Composable
private fun ResultsPage(results: SprintContent.Results, playAgain: PlayAgain?) = GamePage(playAgainFooter(playAgain)) {
    results.notice?.let { Text(it) }
    val large = MaterialTheme.typography.headlineSmall
    results.own?.let { Text(it, style = large, modifier = Modifier.semantics { heading() }) }
    Text(results.status, style = if (results.own == null) large else MaterialTheme.typography.bodyLarge)
    if (results.scores.isNotEmpty()) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("Scores", style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
            Text("With everyone's highest tile", color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Box(
            Modifier
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(14.dp))
                .padding(14.dp),
        ) { PlayerScoreList(results.scores, MaterialTheme.colorScheme.onSurface) }
    }
}
