package com.ktw.circumvent.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.GameRepository
import com.ktw.circumvent.data.GameSource
import com.ktw.circumvent.data.GemMoves
import com.ktw.circumvent.data.HuntDictionary
import com.ktw.circumvent.data.HuntWords
import com.ktw.circumvent.data.SprintMoves
import com.ktw.circumvent.data.SudokuBoards
import com.ktw.circumvent.data.VoiceTools
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.JudgedGuess
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.model.WordGuess
import com.ktw.circumvent.model.WordGuessState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** Keeps the games of one chat up to date while their card, or their screen, shows. */
class ChatGames(
    val chatId: String,
    val uid: String,
    val scope: CoroutineScope,
    val source: GameSource = GameRepository(),
    private val gemMoves: () -> GemMoves = { GemMoves.shared },
    private val huntWords: () -> HuntWords = { HuntWords.shared },
    private val huntDictionary: () -> HuntDictionary = { HuntDictionary.shared },
    private val sprintMoves: () -> SprintMoves = { SprintMoves.shared },
    private val sudokuBoards: () -> SudokuBoards = { SudokuBoards.shared },
    val voiceTools: () -> VoiceTools = { VoiceTools.shared },
) {
    /** The latest game of Word Hunt that was opened. Its time runs on after its screen closes. */
    private var hunt: WordHuntPlay? = null

    /** The same for 2048 Sprint. */
    private var sprint: Sprint2048Play? = null

    private val games = mutableMapOf<String, StateFlow<FollowedGame>>()

    /** People in the games that showed, whose names are needed. Some may have left the chat. */
    var people by mutableStateOf(emptySet<String>())
        private set

    fun follow(gameId: String): StateFlow<FollowedGame> = games.getOrPut(gameId) {
        // Outside the flow, so a card that comes back on screen looks as it did.
        val known = MutableStateFlow(FollowedGame())
        listening(gameId, known).stateIn(scope, SharingStarted.WhileSubscribed(STOP_LISTENING_MS), known.value)
    }

    private fun listening(gameId: String, known: MutableStateFlow<FollowedGame>): Flow<FollowedGame> = channelFlow {
        launch {
            source.observeGame(chatId, gameId)
                .keepListening { problem -> known.update { it.copy(isUnavailable = problem != null && it.game == null) } }
                .collect { game ->
                    known.update { it.copy(game = game ?: it.game, isUnavailable = game == null) }
                    if (game != null) people = people + game.playerIds
                }
        }
        launch {
            known.map { it.canReadResults(uid) }.distinctUntilChanged().collectLatest { canRead ->
                if (!canRead) return@collectLatest
                source.observeResults(chatId, gameId)
                    .keepListening { problem ->
                        known.update { it.copy(areResultsUnavailable = problem != null && it.results == null) }
                    }
                    .collect { results ->
                        known.update { it.copy(results = results ?: it.results, areResultsUnavailable = results == null) }
                    }
            }
        }
        known.collect { send(it) }
    }

    /** Enough questions are loaded to offer Trivia in the + menu. */
    val isTriviaReady: StateFlow<Boolean> by lazy {
        source.observeTriviaReady().stateIn(scope, SharingStarted.WhileSubscribed(STOP_LISTENING_MS), false)
    }

    fun open(gameId: String, kind: GameKind, today: TodaysGame? = null): OpenGame = when (kind) {
        GameKind.WordGuessGame -> WordGuessPlay(gameId, this, today)
        is GameKind.TriviaGame -> TriviaPlay(gameId, kind, this)
        GameKind.GemBlitzGame -> GemBlitzPlay(gameId, this, gemMoves(), today)
        GameKind.WordHuntGame -> hunt?.takeIf { it.gameId == gameId && it.isRunning }
            ?: WordHuntPlay(gameId, this, huntWords(), huntDictionary(), today = today).also { hunt = it }
        GameKind.LinksGame -> LinksPlay(gameId, this, today)
        GameKind.SprintGame -> sprint?.takeIf { it.gameId == gameId && it.isRunning }
            ?: Sprint2048Play(gameId, this, sprintMoves(), today = today).also { sprint = it }
        GameKind.SudokuGame -> SudokuPlay(gameId, this, sudokuBoards(), today)
        GameKind.WordBombGame -> WordBombPlay(gameId, this)
        GameKind.QuickDrawGame -> QuickDrawPlay(gameId, this)
    }

    private companion object {
        /** Longer than turning the phone or scrolling past takes. */
        const val STOP_LISTENING_MS = 5_000L
    }
}

/** The game on the screen. */
sealed interface OpenGame {
    val gameId: String

    fun stop()
}

/** One person's way through a game of Word Guess, from Play to the results. */
data class WordGuessSession(
    val phase: Phase = Phase.READY,
    val guesses: List<JudgedGuess> = emptyList(),
    /** The letters of the next guess, in capitals. */
    val typed: String = "",
    val isSending: Boolean = false,
    /** Why the last guess wasn't taken, or Play didn't work. */
    val problem: String? = null,
    /** How often a guess wasn't taken; each time shakes its row. */
    val refusals: Int = 0,
    /** This person's own result, once the server has sent it. */
    val done: WordGuessState.Done? = null,
    /** Shown above the results. */
    val notice: String? = null,
    val isDeleted: Boolean = false,
    /** Set when this game opened in place of a new one. */
    val today: TodaysGame? = null,
) {
    /** [REVEALING] shows the last guess on the board before going on to the results. */
    enum class Phase { READY, JOINING, GUESSING, REVEALING, RESULTS }

    val canType: Boolean get() = phase == Phase.GUESSING && !isSending

    fun joining() = copy(phase = Phase.JOINING, problem = null)

    /** After Play, or getting back to a game. */
    fun joined(state: WordGuessState): WordGuessSession = when (state) {
        is WordGuessState.Playing -> copy(phase = Phase.GUESSING, guesses = state.guesses, problem = null)
        is WordGuessState.Done -> copy(phase = Phase.RESULTS, guesses = state.guesses, done = state, problem = null)
    }

    fun typing(letter: Char): WordGuessSession =
        if (!canType || typed.length >= WordGuess.WORD_LENGTH) this else copy(typed = typed + letter, problem = null)

    fun erasing(): WordGuessSession = if (canType) copy(typed = typed.dropLast(1), problem = null) else this

    /** Null when there is a guess to send. */
    fun refusingShort(): WordGuessSession? = when {
        !canType -> this
        typed.length < WordGuess.WORD_LENGTH -> refused("Not enough letters.")
        else -> null
    }

    fun sending() = copy(isSending = true, problem = null)

    /** The server's answer to a guess: the whole board. */
    fun judged(state: WordGuessState): WordGuessSession {
        // Another phone may have been faster, or an earlier reply lost: this guess wasn't counted then.
        val isCounted = state.guesses.getOrNull(guesses.size)?.word == typed
        return copy(
            phase = if (state is WordGuessState.Done) Phase.REVEALING else Phase.GUESSING,
            guesses = state.guesses,
            typed = if (isCounted || state is WordGuessState.Done) "" else typed,
            isSending = false,
            done = state as? WordGuessState.Done,
        )
    }

    fun revealed(): WordGuessSession = if (phase == Phase.REVEALING) copy(phase = Phase.RESULTS) else this

    fun failed(error: GameException): WordGuessSession = when {
        error.reason == Reason.DELETED -> copy(isSending = false, isDeleted = true)
        error.reason == Reason.ENDED -> copy(
            phase = Phase.RESULTS,
            isSending = false,
            problem = null,
            notice = if (phase == Phase.GUESSING) "This game ended before you were done, so you're not in the scores." else error.message,
        )
        error.reason == Reason.NOT_JOINED || phase == Phase.JOINING ->
            copy(phase = Phase.READY, isSending = false, problem = error.message)
        // The word stays, so Enter tries again.
        else -> copy(isSending = false).refused(error.message.orEmpty())
    }

    private fun refused(why: String) = copy(problem = why, refusals = refusals + 1)
}

/** Runs a [WordGuessSession] against the server while the game's screen is open. */
class WordGuessPlay(
    override val gameId: String,
    private val games: ChatGames,
    today: TodaysGame? = null,
) : OpenGame {
    private val untouched = WordGuessSession(today = today)
    val followed: StateFlow<FollowedGame> = games.follow(gameId)
    var session by mutableStateOf(untouched)
        private set

    private val job = games.scope.launch {
        followed.collect { game ->
            // Halfway or done already: the guesses are only on the server. Looking at a game
            // without a place doesn't take one; only Play does.
            if (session == untouched && (game.isPlaying(games.uid) || game.hasPlayed(games.uid))) play()
        }
    }

    /** Takes a place, or goes on with the game. */
    fun play() {
        if (session.phase != WordGuessSession.Phase.READY) return
        session = session.joining()
        ask({ joined(it) }) { games.source.join(games.chatId, gameId) }
    }

    fun type(letter: Char) {
        session = session.typing(letter)
    }

    fun erase() {
        session = session.erasing()
    }

    fun enter() {
        session.refusingShort()?.let {
            session = it
            return
        }
        val word = session.typed
        val turn = session.guesses.size
        session = session.sending()
        ask({ judged(it) }) { games.source.guess(games.chatId, gameId, word, turn) }
    }

    private fun ask(answer: WordGuessSession.(WordGuessState) -> WordGuessSession, call: suspend () -> WordGuessState) {
        games.scope.launch {
            try {
                session = session.answer(call())
            } catch (error: GameException) {
                session = session.failed(error)
            }
            if (session.phase == WordGuessSession.Phase.REVEALING) {
                delay(REVEAL_MS + LAST_LOOK_MS)
                session = session.revealed()
            }
        }
    }

    override fun stop() = job.cancel()

    private companion object {
        /** To see the finished board. */
        const val LAST_LOOK_MS = 1_200L
    }
}
