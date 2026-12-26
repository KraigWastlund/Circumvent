package com.ktw.circumvent.ui

import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.HuntDictionary
import com.ktw.circumvent.data.HuntWords
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.HuntGrid
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.model.WordHunt
import com.ktw.circumvent.model.WordHuntEntry
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** What a row of tiles is worth. */
enum class HuntVerdict { FOUND, REPEATED, TOO_SHORT, NOT_A_WORD }

/** A word someone tried. [number] tells two tries of the same word apart. */
data class HuntAttempt(val word: String, val verdict: HuntVerdict, val number: Int)

/** One person's way through a game of Word Hunt, from Play to the results. */
data class WordHuntSession(
    val phase: Phase = Phase.READY,
    val grid: HuntGrid? = null,
    /** Every word in the grid. */
    val findable: Set<String> = emptySet(),
    /** In the order they were found. */
    val words: List<String> = emptyList(),
    val secondsLeft: Int = WordHunt.SECONDS,
    val attempt: HuntAttempt? = null,
    /** This person's own result, once the server has sent it. */
    val own: WordHuntEntry.Played? = null,
    /** Shown above the results. */
    val notice: String? = null,
    /** Why Play or sending didn't work. */
    val problem: String? = null,
    val isDeleted: Boolean = false,
    /** Set when this game opened in place of a new one. */
    val today: TodaysGame? = null,
) {
    enum class Phase { READY, JOINING, HUNTING, SENDING, RESULTS }

    fun judge(word: String): HuntVerdict = when (word) {
        in words -> HuntVerdict.REPEATED
        in findable -> HuntVerdict.FOUND
        else -> if (word.length < WordHunt.MIN_WORD_LENGTH) HuntVerdict.TOO_SHORT else HuntVerdict.NOT_A_WORD
    }

    fun trying(word: String): WordHuntSession {
        val verdict = judge(word)
        return copy(
            words = if (verdict == HuntVerdict.FOUND) words + word else words,
            attempt = HuntAttempt(word, verdict, (attempt?.number ?: 0) + 1),
        )
    }

    fun joining() = copy(phase = Phase.JOINING, problem = null)

    fun played(entry: WordHuntEntry.Played) = copy(phase = Phase.RESULTS, own = entry, problem = null)

    fun failed(error: GameException): WordHuntSession = when {
        error.reason == Reason.DELETED -> copy(isDeleted = true)
        error.reason == Reason.ENDED -> copy(
            phase = Phase.RESULTS,
            problem = null,
            notice = if (phase == Phase.SENDING) {
                "This game ended before your words were sent, so you're not in the scores."
            } else {
                error.message
            },
        )
        else -> copy(phase = if (phase == Phase.JOINING) Phase.READY else phase, problem = error.message)
    }
}

/**
 * Runs a [WordHuntSession]. The words are judged on this phone and kept here until the server has
 * them. The time doesn't stop when the screen closes, so neither does this: the words are sent when
 * it is up, as long as the chat is open. After that, opening the game again sends them.
 *
 * @param clock Milliseconds that go on while the phone sleeps.
 */
class WordHuntPlay(
    override val gameId: String,
    private val games: ChatGames,
    private val saved: HuntWords,
    private val dictionary: HuntDictionary,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
    today: TodaysGame? = null,
) : OpenGame {
    private val untouched = WordHuntSession(today = today)
    val followed: StateFlow<FollowedGame> = games.follow(gameId)
    var session by mutableStateOf(untouched)
        private set

    /** Opening the game again has to go on with this one. */
    val isRunning: Boolean
        get() = !session.isDeleted && session.phase != WordHuntSession.Phase.READY && session.phase != WordHuntSession.Phase.RESULTS

    private val job = games.scope.launch {
        followed.collect { followed ->
            // Halfway or done already. Looking at a game without a place doesn't take one; only Play does.
            if (session == untouched && (followed.isPlaying(games.uid) || followed.hasPlayed(games.uid))) play()
        }
    }

    /** Takes a place, which starts the time, or goes on with the game. */
    fun play() {
        if (session.phase != WordHuntSession.Phase.READY) return
        session = session.joining()
        ask { games.source.joinWordHunt(games.chatId, gameId) }
    }

    private suspend fun hunt(start: WordHuntEntry.Start) {
        val findable = dictionary.wordsIn(start.grid)
        // Only now, so a slow phone doesn't cost any time.
        val endsAt = clock() + start.msLeft
        session = session.copy(
            grid = start.grid,
            findable = findable,
            words = saved.load(games.uid, gameId).filter { it in findable },
        )
        while (true) {
            val msLeft = endsAt - clock()
            if (msLeft <= 0) break
            val seconds = ((msLeft + 999) / 1000).toInt()
            session = session.copy(phase = WordHuntSession.Phase.HUNTING, secondsLeft = seconds)
            // Until the next second begins.
            delay(msLeft - (seconds - 1) * 1000L)
        }
        send()
    }

    /** The finger went over these tiles. */
    fun enter(path: List<Int>) {
        val grid = session.grid ?: return
        // A single tile is a touch by accident.
        if (session.phase != WordHuntSession.Phase.HUNTING || path.size < 2) return
        session = session.trying(grid.spell(path))
        saved.save(games.uid, gameId, session.words)
    }

    fun retry() {
        if (session.phase == WordHuntSession.Phase.SENDING && session.problem != null) send()
    }

    private fun send() {
        session = session.copy(phase = WordHuntSession.Phase.SENDING, problem = null)
        val words = session.words
        ask { games.source.submitWords(games.chatId, gameId, words, WordHunt.score(words)) }
    }

    private fun ask(call: suspend () -> WordHuntEntry) {
        games.scope.launch {
            val entry = try {
                call()
            } catch (error: GameException) {
                session = session.failed(error)
                // Too late for these words. After any other problem they are sent again.
                if (error.reason == Reason.ENDED || error.reason == Reason.DELETED) saved.save(games.uid, gameId, emptyList())
                return@launch
            }
            when (entry) {
                is WordHuntEntry.Start -> hunt(entry)
                is WordHuntEntry.Played -> {
                    session = session.played(entry)
                    saved.save(games.uid, gameId, emptyList())
                }
            }
        }
    }

    override fun stop() = job.cancel()
}
