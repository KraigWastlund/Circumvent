package com.ktw.circumvent.ui

import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.BombAction
import com.ktw.circumvent.model.BombProblem
import com.ktw.circumvent.model.BombReply
import com.ktw.circumvent.model.BombState
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.ServerClock
import com.ktw.circumvent.model.WordBomb
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.Locale

/** What only this phone knows about a game of Word Bomb. Everything else is in the game. */
data class WordBombSession(
    /** What is in the text field. */
    val typed: String = "",
    val isSending: Boolean = false,
    val isStarting: Boolean = false,
    /** Why the last word wasn't taken, or something else didn't work. */
    val problem: String? = null,
    /** How often a word wasn't taken; each time shakes the text field. */
    val refusals: Int = 0,
    val isDeleted: Boolean = false,
) {
    fun refused(why: String) = copy(isSending = false, problem = why, refusals = refusals + 1)
}

/**
 * Follows a game of Word Bomb and tells the server what this person does. While the screen shows,
 * they are in the circle, and this phone is one of those that say when a fuse has burned down.
 *
 * @param clock Milliseconds that go on evenly.
 */
class WordBombPlay(
    override val gameId: String,
    private val games: ChatGames,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
    phoneTime: Long = System.currentTimeMillis(),
) : OpenGame {
    val followed: StateFlow<FollowedGame> = games.follow(gameId)
    var session by mutableStateOf(WordBombSession())
        private set

    // Before `job`, which can already use them.
    private val serverClock = ServerClock(clock, phoneTime)
    private val isHere = MutableStateFlow(false)

    /** Joining and leaving take turns, so they reach the server in order. */
    private val presence = Mutex()

    /** The turn this phone last got a place in. The game says so a moment later. */
    private var askedAt: Int? = null

    /** There is no place, so asking again is no use. */
    private var isOnlyWatching = false

    private val bomb: BombState? get() = followed.value.game?.takeIf { !it.isFinished }?.bomb

    private val job = games.scope.launch {
        launch {
            followed.map { it.game?.bomb?.turn }.distinctUntilChanged().collect {
                session = session.copy(typed = "", isSending = false, isStarting = false, problem = null)
            }
        }
        launch {
            // Also when the server took this person out for not finding any word.
            combine(followed, isHere) { _, here -> here && isMissing() }.distinctUntilChanged().collect { if (it) join() }
        }
        launch {
            combine(followed, isHere) { _, here -> bomb?.takeIf { here }?.let { it.turn to it.now?.endsAt } }
                .distinctUntilChanged()
                .collectLatest { fuse -> fuse?.second?.let { burn(fuse.first, it) } }
        }
        launch {
            // Until the first round the server wants to hear who is still there, so nobody waits for a host who is gone.
            combine(followed, isHere) { _, here -> here && !isOnlyWatching && bomb?.round == 0 }.distinctUntilChanged().collectLatest {
                while (it) {
                    delay(GameLobby.SEEN_MS)
                    presence.withLock { if (isHere.value && !isOnlyWatching) quietly { ask(BombAction.Join) } }
                }
            }
        }
    }

    /** The server's time, which fuses go by. */
    fun now(): Long = serverClock.now()

    /** The screen shows, or no longer does. */
    fun setHere(here: Boolean) {
        if (isHere.value == here) return
        isHere.value = here
        if (!here) {
            askedAt = null
            games.scope.launch {
                presence.withLock {
                    if (!isHere.value) quietly { ask(BombAction.Leave) }
                }
            }
        }
    }

    private fun isMissing(): Boolean = !isOnlyWatching && bomb?.let { games.uid !in it.circle && it.turn != askedAt } == true

    private fun join() {
        games.scope.launch {
            presence.withLock {
                while (isHere.value && isMissing()) {
                    val turn = bomb?.turn
                    val sentAt = clock()
                    try {
                        ask(BombAction.Join)
                        askedAt = turn
                        session = session.copy(problem = null)
                        // A slow first answer tells the time badly. The next one is faster.
                        if (clock() - sentAt > SLOW_MS) quietly { ask(BombAction.Join) }
                    } catch (error: GameException) {
                        isOnlyWatching = error.reason != null
                        failed(error)
                        // Without a connection, until there is one.
                        if (!isOnlyWatching) delay(RETRY_MS)
                    }
                }
            }
        }
    }

    /** Waits for a fuse and says that it has burned down, until the server says what came of it. */
    private suspend fun burn(turn: Int, endsAt: Long) {
        // Whoever has the bomb first, then one phone after the other, so mostly one asks.
        val place = bomb?.let { if (it.now?.uid == games.uid) 0 else it.circle.indexOf(games.uid) + 1 } ?: 0
        while (true) {
            delay((endsAt + WordBomb.GRACE_MS - now()).coerceAtLeast(0) + place * NEXT_PHONE_MS)
            quietly { ask(BombAction.Boom(turn)) }
            delay(RETRY_MS)
        }
    }

    fun type(text: String) {
        session = session.copy(typed = text, problem = null)
    }

    fun start() {
        if (session.isStarting || bomb?.now != null) return
        session = session.copy(isStarting = true, problem = null)
        games.scope.launch {
            try {
                ask(BombAction.Start)
            } catch (error: GameException) {
                failed(error)
            }
            session = session.copy(isStarting = false)
        }
    }

    fun send() {
        val state = bomb ?: return
        val word = session.typed.trim().lowercase(Locale.ROOT)
        if (state.now?.uid != games.uid || session.isSending || word.isEmpty()) return
        state.problemWith(word)?.let {
            session = session.refused(WordBombTexts.problem(it, word, state.now.combo))
            return
        }
        session = session.copy(isSending = true, problem = null)
        games.scope.launch {
            try {
                val problem = ask(BombAction.Word(state.turn, word)).problem ?: return@launch
                // Otherwise the bomb has moved on, which says more than this.
                if (bomb?.turn == state.turn) {
                    session = session.refused(WordBombTexts.problem(problem, word, state.now.combo))
                }
            } catch (error: GameException) {
                failed(error)
            }
        }
    }

    private suspend fun ask(action: BombAction): BombReply {
        val askedAt = clock()
        return games.source.playBomb(games.chatId, gameId, action).also { serverClock.learn(it.now, askedAt) }
    }

    /** For what is tried again, or doesn't matter to this person. */
    private suspend fun quietly(call: suspend () -> Unit) {
        try {
            call()
        } catch (error: GameException) {
            if (error.reason == Reason.DELETED) failed(error)
        }
    }

    private fun failed(error: GameException) {
        session = when (error.reason) {
            Reason.DELETED -> session.copy(isDeleted = true)
            // The game says so itself.
            Reason.ENDED -> session.copy(isSending = false)
            else -> session.copy(isSending = false, problem = error.message)
        }
    }

    override fun stop() {
        setHere(false)
        job.cancel()
    }

    private companion object {
        const val SLOW_MS = 600L
        const val NEXT_PHONE_MS = 300L
        const val RETRY_MS = 1_500L
    }
}
