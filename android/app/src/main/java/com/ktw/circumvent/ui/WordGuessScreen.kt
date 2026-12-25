package com.ktw.circumvent.ui

import android.content.Context
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.GuessPattern
import com.ktw.circumvent.model.JudgedGuess
import com.ktw.circumvent.model.LetterMark
import com.ktw.circumvent.model.WordGuess
import kotlinx.coroutines.delay

/** A game of Word Guess, opened from its card. Closing it loses nothing: the guesses are on the server. */
@Composable
internal fun WordGuessScreen(
    play: WordGuessPlay,
    uid: String,
    name: (String) -> String?,
    /** The starter deleted the card, which closes the game for everyone. */
    isCardDeleted: Boolean,
    onClose: () -> Unit,
) {
    BackHandler(onBack = onClose)
    val followed by play.followed.collectAsStateWithLifecycle()
    WordGuessPage(
        content = if (isCardDeleted) {
            WordGuessContent.Message(Reason.DELETED.text)
        } else {
            WordGuessContent.of(play.session, followed, uid, name)
        },
        onClose = onClose,
        onPlay = play::play,
        onLetter = play::type,
        onEnter = play::enter,
        onBackspace = play::erase,
    )
}

/** Every state of the game's screen, from plain values. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun WordGuessPage(
    content: WordGuessContent,
    onClose: () -> Unit = {},
    onPlay: () -> Unit = {},
    onLetter: (Char) -> Unit = {},
    onEnter: () -> Unit = {},
    onBackspace: () -> Unit = {},
) {
    val context = LocalContext.current
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(WordGuess.NAME) },
                navigationIcon = {
                    IconButton(onClick = onClose) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        Box(
            Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding),
            contentAlignment = Alignment.Center,
        ) {
            when (content) {
                WordGuessContent.Loading -> LoadingMessage("Loading…")
                is WordGuessContent.Message -> CenteredMessage(content.text, "")
                is WordGuessContent.Ready -> ReadyPage(content, onPlay)
                is WordGuessContent.Board -> BoardPage(content, onLetter, onEnter, onBackspace)
                is WordGuessContent.Results -> ResultsPage(content, onShare = { context.shareText(it) })
            }
        }
    }
}

private val PageWidth = 600.dp

@Composable
private fun ScrollingPage(content: @Composable ColumnScope.() -> Unit) = Box(
    Modifier.fillMaxSize().verticalScroll(rememberScrollState()),
    contentAlignment = Alignment.TopCenter,
) {
    Column(
        Modifier.widthIn(max = PageWidth).fillMaxWidth().padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
        content = content,
    )
}

@Composable
private fun ReadyPage(ready: WordGuessContent.Ready, onPlay: () -> Unit) = ScrollingPage {
    Text(ready.played, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
    if (ready.canPlay) {
        Text(
            "Up to ${ChatGame.MAX_PLAYERS} people look for the same secret word of ${WordGuess.WORD_LENGTH} letters. " +
                "You have ${WordGuess.MAX_GUESSES} guesses, and the game stays open for a day. " +
                "You can close it and go on later.",
        )
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Hint('W', LetterMark.CORRECT, "The letter is in the correct spot.")
            Hint('O', LetterMark.PRESENT, "The letter is in the word, in another spot.")
            Hint('R', LetterMark.ABSENT, "The letter isn't in the word.")
        }
        Text("You see everyone's results once you're done.")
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
    if (ready.canPlay) {
        Button(onClick = onPlay, enabled = !ready.isJoining, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
            Text(if (ready.isJoining) "Starting…" else ready.action)
        }
    }
}

@Composable
private fun Hint(letter: Char, mark: LetterMark, text: String) = Row(
    horizontalArrangement = Arrangement.spacedBy(12.dp),
    verticalAlignment = Alignment.CenterVertically,
) {
    SmallTile(letter, mark)
    Text(text, Modifier.weight(1f))
}

@Composable
private fun BoardPage(
    board: WordGuessContent.Board,
    onLetter: (Char) -> Unit,
    onEnter: () -> Unit,
    onBackspace: () -> Unit,
) = BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = 6.dp, vertical = 8.dp)) {
    // The keys get their colors only after the tiles have turned, or they would give those away.
    var turned by remember { mutableStateOf(board.guesses) }
    LaunchedEffect(board.guesses) {
        if (board.guesses.size > turned.size && animationsAreOn()) delay(REVEAL_MS)
        turned = board.guesses
    }
    val grid = @Composable { modifier: Modifier ->
        WordGuessGrid(board.guesses, board.typed, board.refusals, modifier)
    }
    val keys = @Composable { modifier: Modifier ->
        WordGuessKeyboard(WordGuess.keyMarks(turned), board.isEnabled, onLetter, onEnter, onBackspace, modifier)
    }
    // In landscape on a phone there is no room for the keys under the board.
    if (maxHeight < 480.dp && maxWidth > maxHeight) {
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
            grid(Modifier.weight(2f).fillMaxHeight())
            Column(Modifier.weight(3f)) {
                StatusLine(board)
                keys(Modifier.fillMaxWidth())
            }
        }
    } else {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
            grid(Modifier.weight(1f).fillMaxWidth())
            StatusLine(board)
            keys(Modifier.widthIn(max = PageWidth).fillMaxWidth())
        }
    }
}

/** Why a guess wasn't taken, and that one is being checked. TalkBack also hears how the last one was judged. */
@Composable
private fun StatusLine(board: WordGuessContent.Board) = Box(
    Modifier
        .fillMaxWidth()
        .heightIn(min = 44.dp)
        .semantics {
            liveRegion = LiveRegionMode.Polite
            val last = board.guesses.lastOrNull()
            if (board.problem == null && !board.isSending && board.typed.isEmpty() && last != null) {
                contentDescription = last.spoken
            }
        },
    contentAlignment = Alignment.Center,
) {
    when {
        board.isSending -> CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
        board.problem != null -> Text(
            board.problem,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(horizontal = 12.dp),
        )
    }
}

@Composable
private fun ResultsPage(results: WordGuessContent.Results, onShare: (String) -> Unit) = ScrollingPage {
    results.notice?.let { Text(it) }
    results.own?.let {
        Text(it, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
    }
    Text(
        "The word was ${results.word}.",
        style = MaterialTheme.typography.titleMedium,
        fontWeight = FontWeight.SemiBold,
    )
    if (results.guesses.isNotEmpty()) {
        OwnGuesses(results.guesses)
        OutlinedButton(onClick = { onShare(WordGuess.shareText(results.guesses.map(JudgedGuess::marks))) }) {
            Icon(Icons.Outlined.Share, contentDescription = null, modifier = Modifier.size(18.dp))
            Text("Share", Modifier.padding(start = 8.dp))
        }
    }
    Text(results.status)
    if (results.scores.isNotEmpty()) {
        Text("Scores", style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
        Box(
            Modifier
                .fillMaxWidth()
                .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(14.dp))
                .padding(14.dp),
        ) { PlayerScoreList(results.scores, MaterialTheme.colorScheme.onSurface, showPatterns = true) }
    }
}

@Composable
private fun OwnGuesses(guesses: List<JudgedGuess>) = LeftToRight {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        guesses.forEachIndexed { index, guess ->
            Row(
                Modifier.guessSemantics(index + 1, guess),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) { guess.letters.forEach { (letter, mark) -> SmallTile(letter, mark) } }
        }
    }
}

/** Someone's colors without their letters. The score beside it says it in words. */
@Composable
internal fun PatternTiles(pattern: GuessPattern) = LeftToRight {
    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
        pattern.forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                row.forEach { Box(Modifier.size(14.dp).background(it.colors.fill, RoundedCornerShape(3.dp))) }
            }
        }
    }
}

private fun Context.shareText(text: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    runCatching { startActivity(Intent.createChooser(send, null)) }
}
