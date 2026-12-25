package com.ktw.circumvent.ui

import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.SudokuBoards
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.SudokuEntry
import com.ktw.circumvent.model.SudokuGame
import com.ktw.circumvent.model.SudokuMini
import com.ktw.circumvent.model.TodaysGame
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** One person's way through a game of Sudoku Mini, from Play to the results. */
data class SudokuSession(
    val phase: Phase = Phase.READY,
    /** Null until it has begun. */
    val game: SudokuGame? = null,
    val selected: Int? = null,
    /** Digits go in as notes. */
    val isNoting: Boolean = false,
    /** Since the start, without penalties. */
    val seconds: Int = 0,
    /** What the last tap cost. */
    val message: String? = null,
    /** This person's own result, once the server has sent it. */
    val own: SudokuEntry.Played? = null,
    /** Shown above the results. */
    val notice: String? = null,
    /** Why Play or sending didn't work. */
    val problem: String? = null,
    val isDeleted: Boolean = false,
    /** Set when this game opened in place of a new one. */
    val today: TodaysGame? = null,
) {
    /** [SENDING] still shows the full board. */
    enum class Phase { READY, JOINING, PLAYING, SENDING, RESULTS }

    fun joining() = copy(phase = Phase.JOINING, problem = null)

    /** A change that does nothing, such as in a cell that is right already, leaves everything as it is. */
    fun changing(change: SudokuGame.() -> SudokuGame): SudokuSession {
        val old = game ?: return this
        val new = old.change()
        if (phase != Phase.PLAYING || new == old) return this
        val cost = "+${SudokuMini.PENALTY_SECONDS} seconds"
        return copy(
            game = new,
            message = when {
                new.mistakes > old.mistakes -> "${selected?.let { new.digits[it] }} is wrong: $cost"
                new.hinted.size > old.hinted.size -> "Hint: $cost"
                else -> null
            },
        )
    }

    fun played(entry: SudokuEntry.Played) = copy(phase = Phase.RESULTS, own = entry, problem = null)

    fun failed(error: GameException): SudokuSession = when {
        error.reason == Reason.DELETED -> copy(isDeleted = true)
        error.reason == Reason.ENDED -> copy(
            phase = Phase.RESULTS,
            problem = null,
            notice = if (phase == Phase.SENDING) "This game ended before you were done, so you're not in the scores." else error.message,
        )
        error.reason == Reason.NOT_JOINED || phase == Phase.JOINING -> copy(phase = Phase.READY, problem = error.message)
        else -> copy(problem = error.message)
    }
}

/**
 * Runs a [SudokuSession]. The board is played on this phone and kept here after every change, so
 * closing the game loses nothing but time. The server gets it once it is full and right, and
 * measures the time until then.
 *
 * @param clock Milliseconds that go on while the phone sleeps.
 */
class SudokuPlay(
    override val gameId: String,
    private val games: ChatGames,
    private val saved: SudokuBoards,
    today: TodaysGame? = null,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
) : OpenGame {
    private val untouched = SudokuSession(today = today)
    val followed: StateFlow<FollowedGame> = games.follow(gameId)
    var session by mutableStateOf(untouched)
        private set

    // Before `job`, which can already use them.
    private var timer: Job? = null
    private var isStopped = false

    private val job = games.scope.launch {
        followed.collect { followed ->
            // Halfway or done already. Looking at a game without a place doesn't take one; only Play does.
            if (session == untouched && (followed.isPlaying(games.uid) || followed.hasPlayed(games.uid))) play()
        }
    }

    /** Takes a place, which starts the time, or goes on with the game. */
    fun play() {
        if (session.phase != SudokuSession.Phase.READY) return
        session = session.joining()
        games.scope.launch {
            ask { games.source.joinSudoku(games.chatId, gameId) }?.let { entry ->
                when (entry) {
                    is SudokuEntry.Start -> begin(entry)
                    is SudokuEntry.Played -> finish(entry)
                }
            }
        }
    }

    /** With the board as it was left. */
    private fun begin(start: SudokuEntry.Start) {
        val fresh = SudokuGame.of(start.puzzle)
        if (fresh == null) {
            session = session.failed(GameException(null, GameException.UNKNOWN))
            return
        }
        val game = saved.load(games.uid, gameId, fresh)
        session = session.copy(phase = SudokuSession.Phase.PLAYING, game = game, seconds = start.seconds, problem = null)
        // It was full before, but never got there.
        if (game.isSolved) send() else showTime(start.seconds)
    }

    /** Counts on from what the server said. */
    private fun showTime(seconds: Int) {
        if (isStopped) return
        val startedAt = clock() - seconds * 1000L
        timer = games.scope.launch {
            while (session.phase == SudokuSession.Phase.PLAYING) {
                val ms = clock() - startedAt
                session = session.copy(seconds = (ms / 1000).toInt())
                // Until the next second begins.
                delay(1000 - ms % 1000)
            }
        }
    }

    fun select(cell: Int) {
        if (session.phase == SudokuSession.Phase.PLAYING) session = session.copy(selected = cell)
    }

    fun toggleNotes() {
        session = session.copy(isNoting = !session.isNoting)
    }

    /** In the selected cell. */
    fun enter(digit: Int) = change { cell -> if (session.isNoting) noting(cell, digit) else entering(cell, digit) }

    fun erase() = change { erasing(it) }

    fun hint() = change { hinting(it) }

    fun undo() = apply(session.changing { undoing() })

    private fun change(change: SudokuGame.(Int) -> SudokuGame) {
        val cell = session.selected ?: return
        apply(session.changing { change(cell) })
    }

    private fun apply(new: SudokuSession) {
        if (new == session) return
        session = new
        val game = new.game ?: return
        saved.save(games.uid, gameId, game)
        if (game.isSolved) send()
    }

    fun retry() {
        if (session.phase == SudokuSession.Phase.SENDING && session.problem != null) send()
    }

    /** At once: the time runs until the server has it. */
    private fun send() {
        val game = session.game ?: return
        timer?.cancel()
        session = session.copy(phase = SudokuSession.Phase.SENDING, selected = null, message = null, problem = null)
        games.scope.launch {
            val entry = ask { games.source.submitSudoku(games.chatId, gameId, game.digits, game.mistakes, game.hinted.size) }
                ?: return@launch
            delay(LAST_LOOK_MS)
            finish(entry)
        }
    }

    private fun finish(entry: SudokuEntry.Played) {
        session = session.played(entry)
        saved.remove(games.uid, gameId)
    }

    /** Null when it didn't work, which [session] then says. */
    private suspend fun <T : SudokuEntry> ask(call: suspend () -> T): T? = try {
        call()
    } catch (error: GameException) {
        session = session.failed(error)
        // Too late for this board. After any other problem it is sent again.
        if (error.reason == Reason.ENDED || error.reason == Reason.DELETED) saved.remove(games.uid, gameId)
        null
    }

    override fun stop() {
        isStopped = true
        job.cancel()
        timer?.cancel()
    }

    private companion object {
        /** To see the full board. */
        const val LAST_LOOK_MS = 1_000L
    }
}
