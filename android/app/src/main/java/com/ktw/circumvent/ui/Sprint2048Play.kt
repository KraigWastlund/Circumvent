package com.ktw.circumvent.ui

import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.SprintMoves
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.Slide
import com.ktw.circumvent.model.Sprint2048
import com.ktw.circumvent.model.SprintBoard
import com.ktw.circumvent.model.SprintEntry
import com.ktw.circumvent.model.SprintGame
import com.ktw.circumvent.model.SprintTurn
import com.ktw.circumvent.model.TodaysGame
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** The last move, for the board to show. [number] is how many there were, so each one shows once. */
data class SprintMotion(val turn: SprintTurn, val number: Int)

/** One person's way through a game of 2048 Sprint, from Play to the results. */
data class SprintSession(
    val phase: Phase = Phase.READY,
    val board: SprintBoard = emptyList(),
    val score: Int = 0,
    val secondsLeft: Int = Sprint2048.MINUTES * 60,
    val motion: SprintMotion? = null,
    /** This person's own result, once the server has sent it. */
    val own: SprintEntry.Played? = null,
    /** Shown above the results. */
    val notice: String? = null,
    /** Why Play or sending didn't work. */
    val problem: String? = null,
    val isDeleted: Boolean = false,
    /** Set when this game opened in place of a new one. */
    val today: TodaysGame? = null,
) {
    /** [STUCK] still shows the board for a moment when no move is left. */
    enum class Phase { READY, JOINING, PLAYING, STUCK, SENDING, RESULTS }

    fun joining() = copy(phase = Phase.JOINING, problem = null)

    fun played(entry: SprintEntry.Played) = copy(phase = Phase.RESULTS, own = entry, problem = null)

    fun failed(error: GameException): SprintSession = when {
        error.reason == Reason.DELETED -> copy(isDeleted = true)
        error.reason == Reason.ENDED -> copy(
            phase = Phase.RESULTS,
            problem = null,
            notice = if (phase == Phase.SENDING) {
                "This game ended before your score was sent, so you're not in the scores."
            } else {
                error.message
            },
        )
        else -> copy(phase = if (phase == Phase.JOINING) Phase.READY else phase, problem = error.message)
    }
}

/**
 * Runs a [SprintSession]. The game is played on this phone, and its moves are kept here until the
 * server has them. As in [WordHuntPlay], the time doesn't stop when the screen closes, so neither
 * does this: the moves are sent when it is up, as long as the chat is open. After that, opening the
 * game again sends them.
 *
 * @param clock Milliseconds that go on while the phone sleeps.
 */
class Sprint2048Play(
    override val gameId: String,
    private val games: ChatGames,
    private val saved: SprintMoves,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
    today: TodaysGame? = null,
) : OpenGame {
    private val untouched = SprintSession(today = today)
    private var game: SprintGame? = null
    private var moves = emptyList<Slide>()
    private var endsAt = 0L
    private var timer: Job? = null
    val followed: StateFlow<FollowedGame> = games.follow(gameId)
    var session by mutableStateOf(untouched)
        private set

    /** Opening the game again has to go on with this one. */
    val isRunning: Boolean
        get() = !session.isDeleted && session.phase != SprintSession.Phase.READY && session.phase != SprintSession.Phase.RESULTS

    private val job = games.scope.launch {
        followed.collect { followed ->
            // Halfway or done already. Looking at a game without a place doesn't take one; only Play does.
            if (session == untouched && (followed.isPlaying(games.uid) || followed.hasPlayed(games.uid))) play()
        }
    }

    /** Takes a place, which starts the time, or goes on with the game. */
    fun play() {
        if (session.phase != SprintSession.Phase.READY) return
        session = session.joining()
        ask { games.source.joinSprint(games.chatId, gameId) }
    }

    /** From the start, with the moves that were made before. */
    private fun begin(start: SprintEntry.Start) {
        val game = SprintGame(start.seed)
        this.game = game
        moves = saved.load(games.uid, gameId).takeWhile { game.play(it) != null }
        session = session.copy(board = game.board, score = game.score, problem = null)
        endsAt = clock() + start.msLeft
        if (game.isOver || start.msLeft <= 0) return send()
        timer = games.scope.launch {
            while (true) {
                val msLeft = endsAt - clock()
                if (msLeft <= 0) break
                val seconds = ((msLeft + 999) / 1000).toInt()
                session = session.copy(phase = SprintSession.Phase.PLAYING, secondsLeft = seconds)
                // Until the next second begins.
                delay(msLeft - (seconds - 1) * 1000L)
            }
            send()
        }
    }

    fun slide(move: Slide) {
        val game = game ?: return
        // The timer can be a little late, for one after the phone slept.
        if (session.phase != SprintSession.Phase.PLAYING || clock() >= endsAt) return
        val turn = game.play(move) ?: return
        moves = moves + move
        saved.save(games.uid, gameId, moves)
        session = session.copy(board = game.board, score = game.score, motion = SprintMotion(turn, moves.size))
        if (!game.isOver) return
        timer?.cancel()
        session = session.copy(phase = SprintSession.Phase.STUCK)
        games.scope.launch {
            delay(LAST_LOOK_MS)
            send()
        }
    }

    fun retry() {
        if (session.phase == SprintSession.Phase.SENDING && session.problem != null) send()
    }

    private fun send() {
        session = session.copy(phase = SprintSession.Phase.SENDING, problem = null)
        val score = session.score
        ask { games.source.submitSprint(games.chatId, gameId, moves, score) }
    }

    private fun ask(call: suspend () -> SprintEntry) {
        games.scope.launch {
            val entry = try {
                call()
            } catch (error: GameException) {
                session = session.failed(error)
                // Too late for these moves. After any other problem they are sent again.
                if (error.reason == Reason.ENDED || error.reason == Reason.DELETED) saved.save(games.uid, gameId, emptyList())
                return@launch
            }
            when (entry) {
                is SprintEntry.Start -> begin(entry)
                is SprintEntry.Played -> {
                    session = session.played(entry)
                    saved.save(games.uid, gameId, emptyList())
                }
            }
        }
    }

    override fun stop() = job.cancel()

    private companion object {
        /** To see the full board. */
        const val LAST_LOOK_MS = 1_500L
    }
}
