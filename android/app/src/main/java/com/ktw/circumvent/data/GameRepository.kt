package com.ktw.circumvent.data

import com.google.firebase.firestore.DocumentReference
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.functions.FirebaseFunctions
import com.google.firebase.functions.FirebaseFunctionsException
import com.ktw.circumvent.model.BombAction
import com.ktw.circumvent.model.BombReply
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.DrawReply
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.GemBlitzEntry
import com.ktw.circumvent.model.GemMove
import com.ktw.circumvent.model.GuessDraft
import com.ktw.circumvent.model.LinksState
import com.ktw.circumvent.model.Slide
import com.ktw.circumvent.model.SprintEntry
import com.ktw.circumvent.model.StartedGame
import com.ktw.circumvent.model.StrokePart
import com.ktw.circumvent.model.SudokuEntry
import com.ktw.circumvent.model.TriviaEntry
import com.ktw.circumvent.model.TriviaStatus
import com.ktw.circumvent.model.WordGuessState
import com.ktw.circumvent.model.WordHuntEntry
import com.ktw.circumvent.model.WrongGuess
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.tasks.await

/** Where games come from. Everything but listening throws a [GameException]. */
interface GameSource {
    /**
     * Whether Trivia can be played, now and after every change, so it appears without an app
     * update once questions are loaded.
     */
    fun observeTriviaReady(): Flow<Boolean>

    fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>>

    /** Only for people who are done, or once the game has ended. */
    fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>>

    /** Starts a game, which posts its card. For every kind but Trivia it can be one the chat already has. */
    suspend fun start(chatId: String, kind: GameKind): StartedGame

    /** Starts the next game after [gameId], which is over for this person, or gets the one someone else started that way. */
    suspend fun playAgain(chatId: String, kind: GameKind, gameId: String): StartedGame

    /** Takes a place in a game of Word Guess, or gets back to one that was left halfway. */
    suspend fun join(chatId: String, gameId: String): WordGuessState

    /**
     * @param turn How many guesses were there before this one. The server counts nothing when that
     * isn't right, so a guess whose reply was lost can be sent again.
     */
    suspend fun guess(chatId: String, gameId: String, word: String, turn: Int): WordGuessState

    /** Takes a place in a game of Trivia and gets its questions, or the result of someone who has played. */
    suspend fun joinTrivia(chatId: String, gameId: String): TriviaEntry

    /** Sends the picks for all questions. Only the first ones count: after that the same result comes back. */
    suspend fun submit(chatId: String, gameId: String, answers: List<Int>): TriviaEntry.Played

    /** Takes a place in a game of Gem Blitz and gets its board, or the result of someone who has played. */
    suspend fun joinGemBlitz(chatId: String, gameId: String): GemBlitzEntry

    /**
     * Sends all moves. The server plays them again, and its score counts, not this one. Only the first ones count: after
     * that the same result comes back.
     */
    suspend fun submitMoves(chatId: String, gameId: String, moves: List<GemMove>, score: Int): GemBlitzEntry.Played

    /** Takes a place in a game of Word Hunt, which starts the time, and gets its grid, or the result of someone who has played. */
    suspend fun joinWordHunt(chatId: String, gameId: String): WordHuntEntry

    /** Sends all words. The server looks them up again and counts its own score. Only the first ones count, as for moves. */
    suspend fun submitWords(chatId: String, gameId: String, words: List<String>, score: Int): WordHuntEntry.Played

    /** Takes a place in a game of Links, which starts the time, or gets back to one that was left halfway. */
    suspend fun joinLinks(chatId: String, gameId: String): LinksState

    /** Tries four words. [turn] is as for [guess]. */
    suspend fun guessLinks(chatId: String, gameId: String, words: List<String>, turn: Int): LinksState

    /** Takes a place in a game of 2048 Sprint, which starts the time, and gets its seed, or the result of someone who has played. */
    suspend fun joinSprint(chatId: String, gameId: String): SprintEntry

    /** Sends all moves, as [submitMoves] does. */
    suspend fun submitSprint(chatId: String, gameId: String, moves: List<Slide>, score: Int): SprintEntry.Played

    /** Takes a place in a game of Sudoku Mini, which starts the time, and gets its puzzle, or the result of someone who has played. */
    suspend fun joinSudoku(chatId: String, gameId: String): SudokuEntry

    /** Sends the full board, which stops the time. The server checks it. Only the first one counts, as for moves. */
    suspend fun submitSudoku(chatId: String, gameId: String, board: List<Int>, mistakes: Int, hints: Int): SudokuEntry.Played

    /** Says what this person does in a game of Word Bomb. What comes of it is in the game. */
    suspend fun playBomb(chatId: String, gameId: String, action: BombAction): BombReply

    /** Takes a place in a game of Quick Draw, or gets back to it. The person who draws also gets their word this way. */
    suspend fun joinQuickDraw(chatId: String, gameId: String): DrawReply

    suspend fun guessDrawing(chatId: String, gameId: String, round: Int, guess: String): DrawReply

    /** Asks the server to go on because the time is up. It does nothing when someone else was faster. */
    suspend fun nextQuickDraw(chatId: String, gameId: String): DrawReply

    /** The host begins the game. */
    suspend fun startQuickDraw(chatId: String, gameId: String): DrawReply

    /** Closed the game before it began, so someone else can be the host. */
    suspend fun leaveQuickDraw(chatId: String, gameId: String): DrawReply

    /** What has been drawn in a round, in the order it was. */
    fun observeStrokes(chatId: String, gameId: String, round: Int): Flow<Reading<List<StrokePart>>>

    /** Oldest first. */
    fun observeWrongGuesses(chatId: String, gameId: String, round: Int): Flow<Reading<List<WrongGuess>>>

    /** What the others are typing right now. The rules let only the person who draws ask. */
    fun observeDrafts(chatId: String, gameId: String, round: Int): Flow<Reading<List<GuessDraft>>>

    /** Doesn't wait: without a connection it goes out later, or never once the round is over. The same for the next three. */
    fun sendStroke(chatId: String, gameId: String, part: StrokePart)

    fun eraseStrokes(chatId: String, gameId: String, parts: List<StrokePart>)

    /** Shows the person who draws what this one is typing, or nothing any more. */
    fun setDraft(chatId: String, gameId: String, uid: String, round: Int, text: String?)

    /** Says that this person has the game open, or no longer has. */
    fun setWatching(chatId: String, gameId: String, uid: String, isWatching: Boolean)
}

/**
 * Games go through Cloud Functions, so nobody can see an answer before playing or change a result.
 * The app only reads what the rules allow.
 */
class GameRepository(
    private val db: FirebaseFirestore = FirebaseFirestore.getInstance(),
    private val functions: FirebaseFunctions = FirebaseFunctions.getInstance(),
) : GameSource {
    private fun game(chatId: String, gameId: String): DocumentReference =
        db.collection("chats").document(chatId).collection("games").document(gameId)

    override fun observeTriviaReady(): Flow<Boolean> =
        triviaReady(observe(db.collection("gameStatus").document("trivia"), FirestoreMapper::triviaStatus))

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> =
        observe(game(chatId, gameId), GameMapper::game)

    override fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>> =
        observe(game(chatId, gameId).collection("results").document("current"), GameMapper::results)

    private fun <T : Any> observe(ref: DocumentReference, map: (Map<String, *>) -> T?): Flow<Reading<T?>> = callbackFlow {
        // Metadata changes too, so a missing copy on this phone is followed by the server's answer.
        val registration = ref.addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
            if (snapshot == null) {
                close(error ?: IllegalStateException("The game is unavailable."))
                return@addSnapshotListener
            }
            trySend(documentReading(snapshot.data?.let(map), snapshot.exists(), snapshot.metadata.isFromCache))
        }
        awaitClose { registration.remove() }
    }

    override suspend fun start(chatId: String, kind: GameKind): StartedGame =
        call("startGame", GameMapper.startRequest(chatId, kind), GameMapper::started)

    override suspend fun playAgain(chatId: String, kind: GameKind, gameId: String): StartedGame =
        call("startGame", GameMapper.playAgainRequest(chatId, kind, gameId), GameMapper::started)

    override suspend fun join(chatId: String, gameId: String): WordGuessState =
        call("joinGame", GameMapper.joinRequest(chatId, gameId), GameMapper::state)

    override suspend fun guess(chatId: String, gameId: String, word: String, turn: Int): WordGuessState =
        call("guessWord", GameMapper.guessRequest(chatId, gameId, word, turn), GameMapper::state)

    override suspend fun joinTrivia(chatId: String, gameId: String): TriviaEntry =
        call("joinGame", GameMapper.joinRequest(chatId, gameId), GameMapper::triviaEntry)

    override suspend fun submit(chatId: String, gameId: String, answers: List<Int>): TriviaEntry.Played =
        call("submitGame", GameMapper.submitRequest(chatId, gameId, answers)) { GameMapper.triviaEntry(it) as? TriviaEntry.Played }

    override suspend fun joinGemBlitz(chatId: String, gameId: String): GemBlitzEntry =
        call("joinGame", GameMapper.joinRequest(chatId, gameId), GameMapper::gemBlitzEntry)

    override suspend fun submitMoves(chatId: String, gameId: String, moves: List<GemMove>, score: Int): GemBlitzEntry.Played =
        call("submitGame", GameMapper.movesRequest(chatId, gameId, moves, score)) { GameMapper.gemBlitzEntry(it) as? GemBlitzEntry.Played }

    override suspend fun joinWordHunt(chatId: String, gameId: String): WordHuntEntry =
        call("joinGame", GameMapper.joinRequest(chatId, gameId), GameMapper::wordHuntEntry)

    override suspend fun submitWords(chatId: String, gameId: String, words: List<String>, score: Int): WordHuntEntry.Played =
        call("submitGame", GameMapper.wordsRequest(chatId, gameId, words, score)) { GameMapper.wordHuntEntry(it) as? WordHuntEntry.Played }

    override suspend fun joinLinks(chatId: String, gameId: String): LinksState =
        call("joinGame", GameMapper.joinRequest(chatId, gameId), GameMapper::linksState)

    override suspend fun guessLinks(chatId: String, gameId: String, words: List<String>, turn: Int): LinksState =
        call("guessLinks", GameMapper.linksRequest(chatId, gameId, words, turn), GameMapper::linksState)

    override suspend fun joinSprint(chatId: String, gameId: String): SprintEntry =
        call("joinGame", GameMapper.joinRequest(chatId, gameId), GameMapper::sprintEntry)

    override suspend fun submitSprint(chatId: String, gameId: String, moves: List<Slide>, score: Int): SprintEntry.Played =
        call("submitGame", GameMapper.sprintRequest(chatId, gameId, moves, score)) { GameMapper.sprintEntry(it) as? SprintEntry.Played }

    override suspend fun joinSudoku(chatId: String, gameId: String): SudokuEntry =
        call("joinGame", GameMapper.joinRequest(chatId, gameId), GameMapper::sudokuEntry)

    override suspend fun submitSudoku(chatId: String, gameId: String, board: List<Int>, mistakes: Int, hints: Int): SudokuEntry.Played =
        call("submitGame", GameMapper.sudokuRequest(chatId, gameId, board, mistakes, hints)) {
            GameMapper.sudokuEntry(it) as? SudokuEntry.Played
        }

    override suspend fun playBomb(chatId: String, gameId: String, action: BombAction): BombReply =
        call("playWordBomb", GameMapper.bombRequest(chatId, gameId, action), GameMapper::bombReply)

    override suspend fun joinQuickDraw(chatId: String, gameId: String): DrawReply =
        call("playQuickDraw", GameMapper.quickDrawRequest(chatId, gameId, "join"), GameMapper::drawReply)

    override suspend fun guessDrawing(chatId: String, gameId: String, round: Int, guess: String): DrawReply =
        call("playQuickDraw", GameMapper.drawGuessRequest(chatId, gameId, round, guess), GameMapper::drawReply)

    override suspend fun nextQuickDraw(chatId: String, gameId: String): DrawReply =
        call("playQuickDraw", GameMapper.quickDrawRequest(chatId, gameId, "next"), GameMapper::drawReply)

    override suspend fun startQuickDraw(chatId: String, gameId: String): DrawReply =
        call("playQuickDraw", GameMapper.quickDrawRequest(chatId, gameId, "start"), GameMapper::drawReply)

    override suspend fun leaveQuickDraw(chatId: String, gameId: String): DrawReply =
        call("playQuickDraw", GameMapper.quickDrawRequest(chatId, gameId, "leave"), GameMapper::drawReply)

    override fun observeStrokes(chatId: String, gameId: String, round: Int): Flow<Reading<List<StrokePart>>> =
        observeRound(chatId, gameId, "strokes", round) { _, data -> GameMapper.strokePart(data) }
            .mapValue { parts -> parts.sortedWith(compareBy({ it.stroke }, { it.part })) }

    override fun observeWrongGuesses(chatId: String, gameId: String, round: Int): Flow<Reading<List<WrongGuess>>> =
        observeRound(chatId, gameId, "guesses", round, GameMapper::wrongGuess)
            .mapValue { guesses -> guesses.sortedBy { it.at ?: Long.MAX_VALUE } }

    override fun observeDrafts(chatId: String, gameId: String, round: Int): Flow<Reading<List<GuessDraft>>> =
        observeRound(chatId, gameId, "drafts", round, GameMapper::guessDraft)

    private fun <T : Any> observeRound(
        chatId: String,
        gameId: String,
        name: String,
        round: Int,
        map: (String, Map<String, Any>) -> T?,
    ): Flow<Reading<List<T>>> = callbackFlow {
        val query = game(chatId, gameId).collection(name).whereEqualTo("round", round)
        val registration = query.addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
            if (snapshot == null) {
                close(error ?: IllegalStateException("The game is unavailable."))
                return@addSnapshotListener
            }
            trySend(listReading(snapshot.documents.mapNotNull { map(it.id, it.data.orEmpty()) }, snapshot.metadata.isFromCache))
        }
        awaitClose { registration.remove() }
    }.distinctUntilChanged()

    private fun <T> Flow<Reading<T>>.mapValue(change: (T) -> T): Flow<Reading<T>> =
        map { if (it is Reading.Value) Reading.Value(change(it.value), it.fromCache) else it }

    override fun sendStroke(chatId: String, gameId: String, part: StrokePart) {
        game(chatId, gameId).collection("strokes").document(part.id).set(GameMapper.strokeFields(part))
    }

    override fun eraseStrokes(chatId: String, gameId: String, parts: List<StrokePart>) {
        val strokes = game(chatId, gameId).collection("strokes")
        parts.chunked(MAX_BATCH).forEach { some ->
            db.batch().apply { some.forEach { delete(strokes.document(it.id)) } }.commit()
        }
    }

    override fun setDraft(chatId: String, gameId: String, uid: String, round: Int, text: String?) {
        val draft = game(chatId, gameId).collection("drafts").document(uid)
        if (text == null) draft.delete() else draft.set(GameMapper.draftFields(round, text))
    }

    override fun setWatching(chatId: String, gameId: String, uid: String, isWatching: Boolean) {
        val watching = game(chatId, gameId).collection("watching").document(uid)
        if (isWatching) watching.set(mapOf("at" to FieldValue.serverTimestamp())) else watching.delete()
    }

    private suspend fun <T : Any> call(name: String, request: Map<String, Any>, map: (Any?) -> T?): T {
        val reply = try {
            functions.getHttpsCallable(name).call(request).await().getData()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            throw GameException.from(error)
        }
        return map(reply) ?: throw GameException(null, GameException.UNKNOWN)
    }

    private companion object {
        /** Firestore takes 500 changes in one batch. */
        const val MAX_BATCH = 400
    }
}

/** False until the status is known, and when the server says there is none. */
internal fun triviaReady(status: Flow<Reading<TriviaStatus?>>): Flow<Boolean> =
    status.keepListening().map { it?.isReady == true }.onStart { emit(false) }.distinctUntilChanged()

/** Why starting, joining or playing didn't work, with the text to show. */
class GameException(val reason: Reason?, message: String) : Exception(message) {
    /** Codes the server sends in the error's details. */
    enum class Reason(val wire: String, val text: String) {
        FULL("full", "This game is full."),
        ENDED("ended", "This game has ended."),
        DELETED("deleted", "This game was deleted."),
        NOT_READY("notReady", "Games aren't ready yet."),
        NOBODY_TO_PLAY("nobodyToPlay", "There's nobody else in this chat to play with."),

        /** Said the same way whoever blocked whom, so nobody is told they were blocked. */
        UNAVAILABLE("unavailable", "Games aren't available in this chat right now."),
        NOT_JOINED("notJoined", "You don't have a place in this game any more. Close it and tap Play again."),
        NOT_A_WORD("notAWord", "That's not in the word list."),
        NEEDS_PLAYERS("needsPlayers", "At least two people need to have the game open."),
        NOT_HOST("notHost", "Only the host can start the game."),
    }

    constructor(reason: Reason) : this(reason, reason.text)

    companion object {
        const val UNKNOWN = "That didn't work. Try again."

        fun from(error: Throwable): GameException {
            val functionsError = error as? FirebaseFunctionsException
            return of(functionsError?.code?.name, functionsError?.details, ServerErrors.text(error, UNKNOWN))
        }

        /** @param code Null when the server wasn't reached. [text] is for errors without a reason. */
        fun of(code: String?, details: Any?, text: String): GameException {
            val wire = (details as? Map<*, *>)?.get("reason")
            val reason = Reason.entries.firstOrNull { it.wire == wire }
            return when {
                reason != null -> GameException(reason)
                // The functions never say this themselves: they aren't deployed yet.
                code == "NOT_FOUND" -> GameException(Reason.NOT_READY)
                else -> GameException(null, text)
            }
        }
    }
}
