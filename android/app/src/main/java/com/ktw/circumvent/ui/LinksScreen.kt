package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.Links
import com.ktw.circumvent.model.LinksLevel

/** A game of Links, opened from its card. Closing it loses nothing but time: the tries are on the server. */
@Composable
internal fun LinksScreen(
    play: LinksPlay,
    uid: String,
    name: (String) -> String?,
    /** The starter deleted the card, which closes the game for everyone. */
    isCardDeleted: Boolean,
    onClose: () -> Unit,
) {
    BackHandler(onBack = onClose)
    val followed by play.followed.collectAsStateWithLifecycle()
    LinksPage(
        content = if (isCardDeleted) {
            LinksContent.Message(Reason.DELETED.text)
        } else {
            LinksContent.of(play.session, followed, uid, name)
        },
        onClose = onClose,
        onPlay = play::play,
        onToggle = play::toggle,
        onShuffle = play::shuffle,
        onDeselectAll = play::deselectAll,
        onSubmit = play::submit,
    )
}

/** Every state of the game's screen, from plain values. */
@Composable
internal fun LinksPage(
    content: LinksContent,
    onClose: () -> Unit = {},
    onPlay: () -> Unit = {},
    onToggle: (String) -> Unit = {},
    onShuffle: () -> Unit = {},
    onDeselectAll: () -> Unit = {},
    onSubmit: () -> Unit = {},
) {
    val context = LocalContext.current
    GameScaffold(Links.NAME, onClose) {
        when (content) {
            LinksContent.Loading -> LoadingMessage("Loading…")
            is LinksContent.Message -> CenteredMessage(content.text, "")
            is LinksContent.Ready -> ReadyPage(content, onPlay)
            is LinksContent.Board -> BoardPage(content, onToggle, onShuffle, onDeselectAll, onSubmit)
            is LinksContent.Results -> ResultsPage(content, onShare = { context.shareText(it) })
        }
    }
}

@Composable
private fun ReadyPage(ready: LinksContent.Ready, onPlay: () -> Unit) = GamePage(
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
            "Up to ${ChatGame.MAX_PLAYERS} people get the same 16 words. Find the ${Links.GROUP_COUNT} groups of " +
                "${Links.GROUP_SIZE} words that have something in common. Some words seem to fit more than one group.",
        )
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Hint(LinksLevel.YELLOW, "The easiest group")
            Hint(LinksLevel.GREEN, "A bit harder")
            Hint(LinksLevel.BLUE, "Tricky")
            Hint(LinksLevel.PURPLE, "The trickiest, often with a play on words")
        }
        Text(
            "Tap ${Links.GROUP_SIZE} words, then Submit. Your game ends with ${Links.MAX_MISTAKES} mistakes. Most groups win, " +
                "then fewest mistakes, then the fastest time.",
        )
        Text(
            "The time starts when you tap Play and doesn't stop, even if you close the game.",
            fontWeight = FontWeight.SemiBold,
        )
        Text("The game stays open for a day. You see everyone's results once you're done.")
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
private fun Hint(level: LinksLevel, text: String) = Row(
    horizontalArrangement = Arrangement.spacedBy(12.dp),
    verticalAlignment = Alignment.CenterVertically,
) {
    LevelDot(level)
    Text(text, Modifier.weight(1f))
}

@Composable
private fun BoardPage(
    board: LinksContent.Board,
    onToggle: (String) -> Unit,
    onShuffle: () -> Unit,
    onDeselectAll: () -> Unit,
    onSubmit: () -> Unit,
) = BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
    val fontScale = LocalDensity.current.fontScale.coerceAtLeast(1f)
    val gaps = LinksTileGap * (Links.GROUP_COUNT - 1)
    val controls = @Composable {
        MessageLine(board)
        Actions(board, onShuffle, onDeselectAll, onSubmit)
    }
    // In landscape on a phone the rest is beside the words. Everything scrolls when it still doesn't fit.
    if (maxHeight < 480.dp && maxWidth > maxHeight) {
        val row = ((maxHeight - PagePadding * 2 - gaps) / Links.GROUP_COUNT).coerceIn(SmallestRow, LargestRow)
        Row(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(PagePadding),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            LinksGrid(board, row, onToggle, Modifier.weight(1f))
            Column(Modifier.width(SideWidth), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Counters(board)
                controls()
            }
        }
    } else {
        val row = ((maxHeight - PagePadding * 2 - gaps - AroundBoard * fontScale) / Links.GROUP_COUNT).coerceIn(SmallestRow, LargestRow)
        Column(
            Modifier
                .widthIn(max = GamePageWidth)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(PagePadding),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Counters(board)
            LinksGrid(board, row, onToggle)
            controls()
        }
    }
}

private val PagePadding = 12.dp
private val SideWidth = 260.dp
private val SmallestRow = 48.dp
private val LargestRow = 96.dp

/** The numbers, the message and the buttons, with regular text. */
private val AroundBoard = 252.dp

@Composable
private fun Counters(board: LinksContent.Board) = Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
    // Every second would drown out everything else.
    Counter("Time", LinksTexts.time(board.seconds), Modifier.weight(1f), isAnnounced = false)
    Counter(
        "Mistakes left",
        board.mistakesLeft.toString(),
        Modifier.weight(1f),
        valueColor = if (board.mistakesLeft <= 1) MaterialTheme.colorScheme.error else Color.Unspecified,
    )
}

/** "One away!", or that a try is being checked. */
@Composable
private fun MessageLine(board: LinksContent.Board) = Box(
    Modifier.fillMaxWidth().heightIn(min = 40.dp).semantics { liveRegion = LiveRegionMode.Polite },
    contentAlignment = Alignment.Center,
) {
    when {
        board.isSending -> CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
        board.message != null -> Text(
            board.message,
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun Actions(
    board: LinksContent.Board,
    onShuffle: () -> Unit,
    onDeselectAll: () -> Unit,
    onSubmit: () -> Unit,
) = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val padding = PaddingValues(horizontal = 8.dp)
        val modifier = Modifier.weight(1f).heightIn(min = 48.dp)
        OutlinedButton(onShuffle, modifier, enabled = board.canSelect, contentPadding = padding) {
            Text("Shuffle", textAlign = TextAlign.Center)
        }
        OutlinedButton(onDeselectAll, modifier, enabled = board.canSelect && board.selected.isNotEmpty(), contentPadding = padding) {
            Text("Deselect All", textAlign = TextAlign.Center)
        }
    }
    Button(onSubmit, Modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = board.canSubmit) { Text("Submit") }
}

@Composable
private fun ResultsPage(results: LinksContent.Results, onShare: (String) -> Unit) = GamePage {
    results.notice?.let { Text(it) }
    val large = MaterialTheme.typography.headlineSmall
    results.own?.let { own ->
        Column {
            Text(own, style = large, modifier = Modifier.semantics { heading() })
            results.ownDetail?.let { Text(it) }
        }
    }
    Text(results.status, style = if (results.own == null) large else MaterialTheme.typography.bodyLarge)
    Column(verticalArrangement = Arrangement.spacedBy(LinksTileGap)) { results.groups.forEach { GroupBar(it, Modifier.heightIn(min = 56.dp)) } }
    results.ownPattern?.let { pattern ->
        OutlinedButton(onClick = { onShare(Links.shareText(pattern)) }) {
            Icon(Icons.Outlined.Share, contentDescription = null, modifier = Modifier.size(18.dp))
            Text("Share", Modifier.padding(start = 8.dp))
        }
    }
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
