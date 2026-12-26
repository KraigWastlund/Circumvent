package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.StartedGame
import kotlinx.coroutines.launch

/** The button in the results of a game. */
data class PlayAgain(
    val isStarting: Boolean = false,
    /** Why it didn't work. */
    val problem: String? = null,
    val onTap: () -> Unit = {},
)

/** What Play Again starts. Null for the games there is only one of a day. */
val OpenGame.rematchKind: GameKind?
    get() = when (this) {
        is TriviaPlay -> kind
        is GemBlitzPlay -> GameKind.GemBlitzGame
        is WordHuntPlay -> GameKind.WordHuntGame
        is Sprint2048Play -> GameKind.SprintGame
        is WordBombPlay -> GameKind.WordBombGame
        is QuickDrawPlay -> GameKind.QuickDrawGame
        is WordGuessPlay, is LinksPlay, is SudokuPlay -> null
    }

/** Asks the server for the next game after one that is over. Everyone who does gets the same one. */
class Rematches(
    private val games: ChatGames,
    /** Gets the game that was over, and the one to go to. */
    private val onStarted: (OpenGame, GameKind, StartedGame) -> Unit,
) {
    private data class Request(val gameId: String, val problem: String? = null)

    /** The last one. A problem only shows in the game it is about. */
    private var request by mutableStateOf<Request?>(null)

    /** Null for a game without it. */
    fun of(play: OpenGame): PlayAgain? {
        val kind = play.rematchKind ?: return null
        val own = request?.takeIf { it.gameId == play.gameId }
        return PlayAgain(isStarting = own != null && own.problem == null, problem = own?.problem) { start(play, kind) }
    }

    private fun start(play: OpenGame, kind: GameKind) {
        val asked = Request(play.gameId)
        if (request == asked) return
        request = asked
        games.scope.launch {
            val problem = try {
                onStarted(play, kind, games.source.playAgain(games.chatId, kind, play.gameId))
                null
            } catch (error: GameException) {
                error.message
            }
            // Not when Play Again was tapped in another game meanwhile.
            if (request === asked) request = problem?.let { asked.copy(problem = it) }
        }
    }
}

/** For the [GamePage] with a game's results. Null without Play Again. */
internal fun playAgainFooter(playAgain: PlayAgain?): (@Composable () -> Unit)? = playAgain?.let {
    {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            it.problem?.let { problem ->
                Text(
                    problem,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
            Button(it.onTap, Modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = !it.isStarting) {
                Text(if (it.isStarting) "Starting…" else "Play Again")
            }
        }
    }
}
