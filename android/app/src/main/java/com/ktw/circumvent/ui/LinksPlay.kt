package com.ktw.circumvent.ui

import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.Links
import com.ktw.circumvent.model.LinksGroup
import com.ktw.circumvent.model.LinksGuess
import com.ktw.circumvent.model.LinksMark
import com.ktw.circumvent.model.LinksState
import com.ktw.circumvent.model.TodaysGame
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** One person's way through a game of Links, from Play to the results. */
data class LinksSession(
    val phase: Phase = Phase.READY,
    /** The words that aren't in a found group, as they are on the board. */
    val words: List<String> = emptyList(),
    val guesses: List<LinksGuess> = emptyList(),
    val found: List<LinksGroup> = emptyList(),
    /** In the order they were tapped. */
    val selected: List<String> = emptyList(),
    val seconds: Int = 0,
    val isSending: Boolean = false,
    /** "One away!", or why a try or Play didn't work. */
    val message: String? = null,
    /** How often a try wasn't a group; each time shakes the selected words. */
    val misses: Int = 0,
    /** This person's own result, once the server has sent it. */
    val done: LinksState.Done? = null,
    /** Shown above the results. */
    val notice: String? = null,
    val isDeleted: Boolean = false,
    /** Set when this game opened in place of a new one. */
    val today: TodaysGame? = null,
) {
    /** [REVEALING] shows all groups on the board before going on to the results. */
    enum class Phase { READY, JOINING, PLAYING, REVEALING, RESULTS }

    val canSelect: Boolean get() = phase == Phase.PLAYING && !isSending

    val canSubmit: Boolean get() = canSelect && selected.size == Links.GROUP_SIZE

    val mistakesLeft: Int get() = Links.MAX_MISTAKES - guesses.count { it.mark != LinksMark.CORRECT }

    fun joining() = copy(phase = Phase.JOINING, message = null)

    /** After Play, or getting back to a game. */
    fun joined(state: LinksState): LinksSession = when (state) {
        is LinksState.Playing -> copy(phase = Phase.PLAYING, message = null).withBoard(state)
        is LinksState.Done -> copy(phase = Phase.RESULTS, guesses = state.guesses, done = state, message = null)
    }

    /** Selects a word, or takes it back. A fifth word does nothing. */
    fun toggling(word: String): LinksSession = when {
        !canSelect || word !in words -> this
        word in selected -> copy(selected = selected - word, message = null)
        selected.size < Links.GROUP_SIZE -> copy(selected = selected + word, message = null)
        else -> this
    }

    fun deselecting(): LinksSession = if (canSelect) copy(selected = emptyList(), message = null) else this

    fun shuffling(shuffle: (List<String>) -> List<String>): LinksSession = if (canSelect) copy(words = shuffle(words)) else this

    /** Whether these four were tried before. That would be a mistake for nothing. */
    val isRepeat: Boolean get() = guesses.any { it.words.toSet() == selected.toSet() }

    fun repeating() = copy(message = "You already tried those four.", misses = misses + 1)

    fun sending() = copy(isSending = true, message = null)

    /** The server's answer to a try: the whole board. */
    fun judged(state: LinksState): LinksSession {
        // Another phone may have been faster, or an earlier reply lost: this try wasn't counted then.
        val mark = state.guesses.getOrNull(guesses.size)?.takeIf { it.words.toSet() == selected.toSet() }?.mark
        val next = copy(isSending = false, misses = if (mark == null || mark == LinksMark.CORRECT) misses else misses + 1)
        return when (state) {
            is LinksState.Playing -> next.withBoard(state).copy(
                message = when (mark) {
                    LinksMark.ONE_AWAY -> "One away!"
                    LinksMark.WRONG -> "Not a group."
                    LinksMark.CORRECT, null -> null
                },
            )
            is LinksState.Done -> {
                val isSolved = state.guesses.count { it.mark == LinksMark.CORRECT } == Links.GROUP_COUNT
                next.copy(
                    phase = Phase.REVEALING,
                    guesses = state.guesses,
                    // Those that weren't found come last.
                    found = found + state.results.groups.filter { it !in found },
                    words = emptyList(),
                    selected = emptyList(),
                    message = if (isSolved) "You found them all!" else "No more mistakes left.",
                    done = state,
                )
            }
        }
    }

    /** Keeps the order the words were shuffled to. */
    private fun withBoard(board: LinksState.Playing): LinksSession {
        val gone = board.found.flatMap { it.words }.toSet()
        val known = words.ifEmpty { board.words }
        return copy(
            words = known.filter { it !in gone },
            guesses = board.guesses,
            found = board.found,
            selected = selected.filter { it !in gone },
            seconds = board.seconds,
        )
    }

    fun revealed(): LinksSession = if (phase == Phase.REVEALING) copy(phase = Phase.RESULTS) else this

    fun failed(error: GameException): LinksSession = when {
        error.reason == Reason.DELETED -> copy(isSending = false, isDeleted = true)
        error.reason == Reason.ENDED -> copy(
            phase = Phase.RESULTS,
            isSending = false,
            message = null,
            notice = if (phase == Phase.PLAYING) "This game ended before you were done, so you're not in the scores." else error.message,
        )
        error.reason == Reason.NOT_JOINED || phase == Phase.JOINING ->
            copy(phase = Phase.READY, isSending = false, message = error.message)
        // The words stay selected, so Submit tries again.
        else -> copy(isSending = false, message = error.message)
    }
}

/**
 * Runs a [LinksSession] against the server while the game's screen is open.
 *
 * @param clock Milliseconds that go on while the phone sleeps.
 */
class LinksPlay(
    override val gameId: String,
    private val games: ChatGames,
    today: TodaysGame? = null,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
) : OpenGame {
    private val untouched = LinksSession(today = today)
    val followed: StateFlow<FollowedGame> = games.follow(gameId)
    var session by mutableStateOf(untouched)
        private set

    // Before `job`, which can already use them.
    private var timer: Job? = null
    private var isStopped = false

    private val job = games.scope.launch {
        followed.collect { game ->
            // Halfway or done already: the tries are only on the server. Looking at a game
            // without a place doesn't take one; only Play does.
            if (session == untouched && (game.isPlaying(games.uid) || game.hasPlayed(games.uid))) play()
        }
    }

    /** Takes a place, which starts the time, or goes on with the game. */
    fun play() {
        if (session.phase != LinksSession.Phase.READY) return
        session = session.joining()
        ask({ joined(it) }) { games.source.joinLinks(games.chatId, gameId) }
    }

    fun toggle(word: String) {
        session = session.toggling(word)
    }

    fun deselectAll() {
        session = session.deselecting()
    }

    fun shuffle() {
        session = session.shuffling { it.shuffled() }
    }

    fun submit() {
        if (!session.canSubmit) return
        if (session.isRepeat) {
            session = session.repeating()
            return
        }
        val words = session.selected
        val turn = session.guesses.size
        session = session.sending()
        ask({ judged(it) }) { games.source.guessLinks(games.chatId, gameId, words, turn) }
    }

    private fun ask(answer: LinksSession.(LinksState) -> LinksSession, call: suspend () -> LinksState) {
        games.scope.launch {
            try {
                val state = call()
                session = session.answer(state)
                if (state is LinksState.Playing) showTime(state.seconds)
            } catch (error: GameException) {
                session = session.failed(error)
            }
            if (session.phase == LinksSession.Phase.REVEALING) {
                delay(LAST_LOOK_MS)
                session = session.revealed()
            }
        }
    }

    /** Counts on from what the server said. */
    private fun showTime(seconds: Int) {
        timer?.cancel()
        if (isStopped) return
        val startedAt = clock() - seconds * 1000L
        timer = games.scope.launch {
            while (session.phase == LinksSession.Phase.PLAYING) {
                val ms = clock() - startedAt
                session = session.copy(seconds = (ms / 1000).toInt())
                // Until the next second begins.
                delay(1000 - ms % 1000)
            }
        }
    }

    override fun stop() {
        isStopped = true
        job.cancel()
        timer?.cancel()
    }

    private companion object {
        /** To see all groups on the board. */
        const val LAST_LOOK_MS = 2_500L
    }
}
