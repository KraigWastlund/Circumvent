package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.WordHunt

/** A game of Word Hunt, opened from its card. Closing it doesn't stop the time. */
@Composable
internal fun WordHuntScreen(
    play: WordHuntPlay,
    uid: String,
    name: (String) -> String?,
    /** The starter deleted the card, which closes the game for everyone. */
    isCardDeleted: Boolean,
    playAgain: PlayAgain?,
    onClose: () -> Unit,
) {
    BackHandler(onBack = onClose)
    val followed by play.followed.collectAsStateWithLifecycle()
    WordHuntPage(
        content = if (isCardDeleted) {
            WordHuntContent.Message(Reason.DELETED.text)
        } else {
            WordHuntContent.of(play.session, followed, uid, name)
        },
        onClose = onClose,
        onPlay = play::play,
        onEnter = play::enter,
        onRetry = play::retry,
        playAgain = playAgain,
    )
}

/** Every state of the game's screen, from plain values. */
@Composable
internal fun WordHuntPage(
    content: WordHuntContent,
    onClose: () -> Unit = {},
    onPlay: () -> Unit = {},
    onEnter: (List<Int>) -> Unit = {},
    onRetry: () -> Unit = {},
    playAgain: PlayAgain? = null,
) = GameScaffold(WordHunt.NAME, onClose) {
    when (content) {
        WordHuntContent.Loading -> LoadingMessage("Loading…")
        is WordHuntContent.Message -> CenteredMessage(content.text, "")
        is WordHuntContent.Ready -> ReadyPage(content, onPlay)
        is WordHuntContent.Board -> BoardPage(content, onEnter)
        WordHuntContent.Sending -> LoadingMessage("Time's up! Sending your words…")
        is WordHuntContent.SendFailed -> LoadFailedMessage("Your words weren't sent", content.why, onRetry)
        is WordHuntContent.Results -> ResultsPage(content, playAgain)
    }
}

@Composable
private fun ReadyPage(ready: WordHuntContent.Ready, onPlay: () -> Unit) = GamePage(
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
            "Up to ${ChatGame.MAX_PLAYERS} people get the same 16 letters. You have ${WordHunt.SECONDS} seconds to find as " +
                "many words as you can, and the game stays open for a day.",
        )
        Text(
            "Swipe from letter to neighboring letter, also diagonally. Or tap them one by one, and the last one twice. " +
                "A word has ${WordHunt.MIN_WORD_LENGTH} letters or more and uses each tile once.",
        )
        Text("Long words score a lot more: 100 points for 3 letters, 400 for 4, and up to 2,200 for 8 or more.")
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

@Composable
private fun BoardPage(board: WordHuntContent.Board, onEnter: (List<Int>) -> Unit) = BoxWithConstraints(
    Modifier.fillMaxSize().padding(horizontal = 16.dp, vertical = 12.dp),
    contentAlignment = Alignment.Center,
) {
    val trace = remember(board.grid) { HuntTrace(board.grid) }
    val fontScale = LocalDensity.current.fontScale.coerceAtLeast(1f)
    // In landscape on a phone the numbers and words are beside the board.
    if (maxHeight < 480.dp && maxWidth > maxHeight) {
        val side = min(maxHeight, maxWidth - SideWidth - 16.dp)
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
            WordHuntGrid(board, trace, side, onEnter)
            Column(Modifier.width(SideWidth).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Counters(board)
                WordLine(board, trace)
                FoundWords(board)
            }
        }
    } else {
        val width = min(maxWidth, MaxBoard)
        val room = maxHeight - AboveBoard * fontScale
        // On a small phone with large text, the letters matter more than the list of words.
        val hasWords = room - WordsHeight * fontScale >= SmallBoard
        val side = min(width, if (hasWords) room - WordsHeight * fontScale else room)
        Column(
            Modifier.width(width).fillMaxHeight(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Counters(board)
            WordLine(board, trace)
            WordHuntGrid(board, trace, side, onEnter)
            if (hasWords) FoundWords(board)
        }
    }
}

private val SideWidth = 230.dp
private val MaxBoard = 480.dp

private val SmallBoard = 260.dp

/** The numbers and the word, with regular text. */
private val AboveBoard = 130.dp

/** A few lines of found words. */
private val WordsHeight = 70.dp
private const val HURRY_SECONDS = 10

@Composable
private fun Counters(board: WordHuntContent.Board) = Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
    val isEnding = board.secondsLeft <= HURRY_SECONDS
    Counter(
        "Time",
        WordHuntTexts.time(board.secondsLeft),
        Modifier.weight(1f),
        valueColor = if (isEnding) MaterialTheme.colorScheme.error else Color.Unspecified,
        // Every second would drown out everything else.
        isAnnounced = board.secondsLeft == 30 || board.secondsLeft == HURRY_SECONDS,
    )
    Counter("Score", GemBlitz.number(board.score), Modifier.weight(1f), isAnnounced = false)
}

/** The word under the finger, or what became of the last one. */
@Composable
private fun WordLine(board: WordHuntContent.Board, trace: HuntTrace) = Box(
    Modifier.fillMaxWidth().heightIn(min = 40.dp).semantics { liveRegion = LiveRegionMode.Polite },
    contentAlignment = Alignment.Center,
) {
    val word = board.grid.spell(trace.path)
    val verdict = if (word.isEmpty()) board.attempt?.verdict else board.judge(word)
    val text = when {
        word.isEmpty() -> board.attempt?.let(WordHuntTexts::attempt) ?: "Swipe to make a word"
        verdict == HuntVerdict.FOUND -> WordHuntTexts.worth(word)
        else -> WordHuntTexts.capitals(word)
    }
    val isMarked = verdict == HuntVerdict.FOUND || word.isNotEmpty()
    val colors = verdict?.takeIf { isMarked }?.let { huntColors(it) }
    Text(
        text,
        color = colors?.letter ?: MaterialTheme.colorScheme.onSurfaceVariant,
        style = MaterialTheme.typography.titleMedium,
        fontWeight = if (isMarked) FontWeight.Bold else FontWeight.Normal,
        textAlign = TextAlign.Center,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .background(colors?.fill ?: Color.Transparent, CircleShape)
            .padding(horizontal = 14.dp, vertical = 6.dp),
    )
}

/** Newest first, so the last one is always in sight. */
@Composable
private fun ColumnScope.FoundWords(board: WordHuntContent.Board) = Column(
    Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()),
    verticalArrangement = Arrangement.spacedBy(4.dp),
) {
    if (board.words.isEmpty()) return@Column
    Text(
        "${WordHuntTexts.words(board.words.size)} found",
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    Text(
        board.words.asReversed().joinToString("   ", transform = WordHuntTexts::capitals),
        style = MaterialTheme.typography.bodyMedium,
    )
}

@Composable
private fun ResultsPage(results: WordHuntContent.Results, playAgain: PlayAgain?) = GamePage(playAgainFooter(playAgain)) {
    results.notice?.let { Text(it) }
    val large = MaterialTheme.typography.headlineSmall
    results.own?.let { Text(it, style = large, modifier = Modifier.semantics { heading() }) }
    Text(results.status, style = if (results.own == null) large else MaterialTheme.typography.bodyLarge)
    if (results.scores.isNotEmpty()) {
        Section("Scores") { PlayerScoreList(results.scores, MaterialTheme.colorScheme.onSurface) }
    }
    if (results.words.isNotEmpty()) {
        Section("Your words") {
            results.words.forEach { word ->
                Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
                    Text(WordHuntTexts.capitals(word), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                    Text(GemBlitz.number(WordHunt.points(word)), style = MaterialTheme.typography.bodyMedium)
                }
            }
        }
    }
}

@Composable
private fun Section(title: String, content: @Composable ColumnScope.() -> Unit) {
    Text(title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
    Column(
        Modifier
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(14.dp))
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
        content = content,
    )
}
