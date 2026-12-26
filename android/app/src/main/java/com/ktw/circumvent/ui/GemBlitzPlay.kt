package com.ktw.circumvent.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.GemMoves
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.GemBlitzEntry
import com.ktw.circumvent.model.GemBoard
import com.ktw.circumvent.model.GemGame
import com.ktw.circumvent.model.GemMove
import com.ktw.circumvent.model.GemTurn
import com.ktw.circumvent.model.TodaysGame
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** What the board has to show before the next move can be made. */
sealed interface GemMotion {
    val move: GemMove

    /** @param before The board and score as they were. */
    data class Turn(override val move: GemMove, val before: GemBoard, val scoreBefore: Int, val turn: GemTurn) : GemMotion

    /** The two gems go back to where they were. */
    data class Refusal(override val move: GemMove) : GemMotion
}

/** One person's way through a game of Gem Blitz, from Play to the results. */
data class GemBlitzSession(
    val phase: Phase = Phase.READY,
    /** After all moves so far. */
    val board: GemBoard = emptyList(),
    val score: Int = 0,
    val movesLeft: Int = GemBlitz.MOVES_PER_GAME,
    /** Until the screen has shown it. */
    val motion: GemMotion? = null,
    /** This person's own result, once the server has sent it. */
    val own: GemBlitzEntry.Played? = null,
    /** Shown above the results. */
    val notice: String? = null,
    /** Why Play or sending didn't work. */
    val problem: String? = null,
    val isDeleted: Boolean = false,
    /** Set when this game opened in place of a new one. */
    val today: TodaysGame? = null,
) {
    enum class Phase { READY, JOINING, PLAYING, SENDING, RESULTS }

    val canMove: Boolean get() = phase == Phase.PLAYING && motion == null && movesLeft > 0

    fun joining() = copy(phase = Phase.JOINING, problem = null)

    fun played(entry: GemBlitzEntry.Played) = copy(phase = Phase.RESULTS, own = entry, problem = null)

    fun failed(error: GameException): GemBlitzSession = when {
        error.reason == Reason.DELETED -> copy(isDeleted = true)
        error.reason == Reason.ENDED -> copy(
            phase = Phase.RESULTS,
            problem = null,
            notice = if (phase == Phase.SENDING) {
                "This game ended before you were done, so you're not in the scores."
            } else {
                error.message
            },
        )
        else -> copy(phase = if (phase == Phase.JOINING) Phase.READY else phase, problem = error.message)
    }
}

/**
 * Runs a [GemBlitzSession]. The game is played on this phone, and its moves are kept here until the
 * server has them, so closing the screen or losing the connection loses nothing.
 */
class GemBlitzPlay(
    override val gameId: String,
    private val games: ChatGames,
    private val saved: GemMoves,
    today: TodaysGame? = null,
) : OpenGame {
    private val untouched = GemBlitzSession(today = today)
    private var game: GemGame? = null
    private var moves = emptyList<GemMove>()
    val followed: StateFlow<FollowedGame> = games.follow(gameId)
    var session by mutableStateOf(untouched)
        private set

    private val job = games.scope.launch {
        followed.collect { followed ->
            // Halfway or done already. Looking at a game without a place doesn't take one; only Play does.
            if (session == untouched && (followed.isPlaying(games.uid) || followed.hasPlayed(games.uid))) play()
        }
    }

    /** Takes a place, or goes on with the game. */
    fun play() {
        if (session.phase != GemBlitzSession.Phase.READY) return
        session = session.joining()
        ask { games.source.joinGemBlitz(games.chatId, gameId) }
    }

    /** From the start, with the moves that were made before. */
    private fun begin(seed: Long) {
        val game = GemGame(seed)
        this.game = game
        moves = saved.load(games.uid, gameId).take(GemBlitz.MOVES_PER_GAME).takeWhile { game.play(it) != null }
        session = session.copy(phase = GemBlitzSession.Phase.PLAYING, problem = null).after(game)
        sendWhenDone()
    }

    private fun GemBlitzSession.after(game: GemGame) =
        copy(board = game.board, score = game.score, movesLeft = GemBlitz.MOVES_PER_GAME - moves.size)

    fun swap(move: GemMove) {
        val game = game ?: return
        if (!session.canMove) return
        val before = game.board
        val scoreBefore = game.score
        val turn = game.play(move)
        if (turn == null) {
            session = session.copy(motion = GemMotion.Refusal(move))
            return
        }
        moves = moves + move
        saved.save(games.uid, gameId, moves)
        session = session.after(game).copy(motion = GemMotion.Turn(move, before, scoreBefore, turn))
    }

    /** The screen is done with [motion]. */
    fun shown(motion: GemMotion) {
        if (session.motion !== motion) return
        session = session.copy(motion = null)
        sendWhenDone()
    }

    fun retry() {
        if (session.phase == GemBlitzSession.Phase.SENDING && session.problem != null) send()
    }

    private fun sendWhenDone() {
        if (session.phase == GemBlitzSession.Phase.PLAYING && session.movesLeft == 0) send()
    }

    private fun send() {
        session = session.copy(phase = GemBlitzSession.Phase.SENDING, problem = null)
        val score = session.score
        ask { games.source.submitMoves(games.chatId, gameId, moves, score) }
    }

    private fun ask(call: suspend () -> GemBlitzEntry) {
        games.scope.launch {
            try {
                when (val entry = call()) {
                    is GemBlitzEntry.Start -> begin(entry.seed)
                    is GemBlitzEntry.Played -> {
                        session = session.played(entry)
                        saved.save(games.uid, gameId, emptyList())
                    }
                }
            } catch (error: GameException) {
                session = session.failed(error)
            }
        }
    }

    override fun stop() = job.cancel()
}
