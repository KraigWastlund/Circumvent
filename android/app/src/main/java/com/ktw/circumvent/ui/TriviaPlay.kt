package com.ktw.circumvent.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.TriviaEntry
import com.ktw.circumvent.model.TriviaQuestion
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/**
 * One person's way through a game of Trivia, from Play to the results. The answers are only kept
 * here until they are sent: closing the screen and playing again starts at question 1.
 */
data class TriviaSession(
    val phase: Phase = Phase.READY,
    val questions: List<TriviaQuestion> = emptyList(),
    /** Choices for the questions that are behind. */
    val picks: List<Int> = emptyList(),
    /** The choice for the current question, until Next. */
    val choice: Int? = null,
    /** This person's own result, once the server has sent it. */
    val own: TriviaEntry.Played? = null,
    /** Shown above the results. */
    val notice: String? = null,
    /** Why Play or sending didn't work. */
    val problem: String? = null,
    val isDeleted: Boolean = false,
) {
    enum class Phase { READY, JOINING, ANSWERING, SENDING, RESULTS }

    /** Closing now would lose answers. Those on their way are safe. */
    val hasUnsentAnswers: Boolean
        get() = !isDeleted && when (phase) {
            Phase.ANSWERING -> choice != null || picks.isNotEmpty()
            Phase.SENDING -> problem != null
            else -> false
        }

    fun joining() = copy(phase = Phase.JOINING, problem = null)

    /** After Play, sending answers, or getting back to a game that was played before. */
    fun entered(entry: TriviaEntry): TriviaSession = when (entry) {
        is TriviaEntry.Questions ->
            copy(phase = Phase.ANSWERING, questions = entry.questions, picks = emptyList(), choice = null, problem = null)
        is TriviaEntry.Played -> copy(phase = Phase.RESULTS, own = entry, problem = null)
    }

    fun choosing(index: Int): TriviaSession =
        if (phase == Phase.ANSWERING && index in questions[picks.size].choices.indices) copy(choice = index) else this

    /** Goes on to the next question. After the last one the picks are ready to send. */
    fun next(): TriviaSession {
        if (phase != Phase.ANSWERING || choice == null) return this
        val all = picks + choice
        return copy(phase = if (all.size == questions.size) Phase.SENDING else phase, picks = all, choice = null)
    }

    fun retrying() = copy(problem = null)

    fun failed(error: GameException): TriviaSession = when {
        error.reason == Reason.DELETED -> copy(isDeleted = true)
        error.reason == Reason.ENDED -> copy(
            phase = Phase.RESULTS,
            problem = null,
            notice = if (phase == Phase.SENDING) "This game has ended, so your answers weren't counted." else error.message,
        )
        else -> copy(phase = if (phase == Phase.JOINING) Phase.READY else phase, problem = error.message)
    }
}

/**
 * Runs a [TriviaSession] against the server while the game's screen is open. Answers that are
 * already being sent go through even if the screen is closed.
 */
class TriviaPlay(
    override val gameId: String,
    val kind: GameKind.TriviaGame,
    private val games: ChatGames,
) : OpenGame {
    val followed: StateFlow<FollowedGame> = games.follow(gameId)
    var session by mutableStateOf(TriviaSession())
        private set

    private val job = games.scope.launch {
        followed.first { it.hasPlayed(games.uid) }
        loadOwnResult()
    }

    /** Takes a place. Only Play does this, so looking at a game leaves the places alone. */
    fun play() {
        if (session.phase != TriviaSession.Phase.READY) return
        session = session.joining()
        ask { games.source.joinTrivia(games.chatId, gameId) }
    }

    /**
     * Gets the picks of someone who played before, which only the server has. The results show
     * without them until then, or if it fails.
     */
    private suspend fun loadOwnResult() {
        if (session.phase != TriviaSession.Phase.READY) return
        try {
            val entry = games.source.joinTrivia(games.chatId, gameId)
            if (entry is TriviaEntry.Played && session.phase == TriviaSession.Phase.READY) session = session.entered(entry)
        } catch (error: GameException) {
            if (error.reason == Reason.DELETED) session = session.failed(error)
        }
    }

    fun choose(index: Int) {
        session = session.choosing(index)
    }

    fun next() {
        if (session.phase != TriviaSession.Phase.ANSWERING) return
        session = session.next()
        if (session.phase == TriviaSession.Phase.SENDING) send()
    }

    fun retry() {
        if (session.phase != TriviaSession.Phase.SENDING || session.problem == null) return
        session = session.retrying()
        send()
    }

    private fun send() {
        val answers = session.picks
        ask { games.source.submit(games.chatId, gameId, answers) }
    }

    private fun ask(call: suspend () -> TriviaEntry) {
        games.scope.launch {
            session = try {
                val entry = call()
                session.entered(entry)
            } catch (error: GameException) {
                session.failed(error)
            }
        }
    }

    override fun stop() = job.cancel()
}
