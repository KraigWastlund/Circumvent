package com.ktw.circumvent

import com.ktw.circumvent.data.GameSource
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.BombAction
import com.ktw.circumvent.model.BombReply
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.GemBlitzEntry
import com.ktw.circumvent.model.GemMove
import com.ktw.circumvent.model.GuessDraft
import com.ktw.circumvent.model.LinksState
import com.ktw.circumvent.model.Slide
import com.ktw.circumvent.model.SprintEntry
import com.ktw.circumvent.model.DrawReply
import com.ktw.circumvent.model.StartedGame
import com.ktw.circumvent.model.StrokePart
import com.ktw.circumvent.model.WrongGuess
import com.ktw.circumvent.model.SudokuEntry
import com.ktw.circumvent.model.TriviaEntry
import com.ktw.circumvent.model.WordGuessState
import com.ktw.circumvent.model.WordHuntEntry
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow

/** A server that does nothing. Each test's own one does what the test needs. */
internal open class FakeGameSource : GameSource {
    override fun observeTriviaReady(): Flow<Boolean> = emptyFlow()
    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> = emptyFlow()
    override fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>> = emptyFlow()
    override suspend fun start(chatId: String, kind: GameKind): StartedGame = error("Not used")
    override suspend fun playAgain(chatId: String, kind: GameKind, gameId: String): StartedGame = error("Not used")
    override suspend fun join(chatId: String, gameId: String): WordGuessState = error("Not used")
    override suspend fun guess(chatId: String, gameId: String, word: String, turn: Int): WordGuessState = error("Not used")
    override suspend fun joinTrivia(chatId: String, gameId: String): TriviaEntry = error("Not used")
    override suspend fun submit(chatId: String, gameId: String, answers: List<Int>): TriviaEntry.Played = error("Not used")
    override suspend fun joinGemBlitz(chatId: String, gameId: String): GemBlitzEntry = error("Not used")
    override suspend fun submitMoves(chatId: String, gameId: String, moves: List<GemMove>, score: Int): GemBlitzEntry.Played =
        error("Not used")
    override suspend fun joinWordHunt(chatId: String, gameId: String): WordHuntEntry = error("Not used")
    override suspend fun submitWords(chatId: String, gameId: String, words: List<String>, score: Int): WordHuntEntry.Played =
        error("Not used")
    override suspend fun joinLinks(chatId: String, gameId: String): LinksState = error("Not used")
    override suspend fun guessLinks(chatId: String, gameId: String, words: List<String>, turn: Int): LinksState = error("Not used")
    override suspend fun joinSprint(chatId: String, gameId: String): SprintEntry = error("Not used")
    override suspend fun submitSprint(chatId: String, gameId: String, moves: List<Slide>, score: Int): SprintEntry.Played =
        error("Not used")
    override suspend fun joinSudoku(chatId: String, gameId: String): SudokuEntry = error("Not used")
    override suspend fun submitSudoku(chatId: String, gameId: String, board: List<Int>, mistakes: Int, hints: Int): SudokuEntry.Played =
        error("Not used")
    override suspend fun playBomb(chatId: String, gameId: String, action: BombAction): BombReply = error("Not used")
    override suspend fun joinQuickDraw(chatId: String, gameId: String): DrawReply = error("Not used")
    override suspend fun guessDrawing(chatId: String, gameId: String, round: Int, guess: String): DrawReply = error("Not used")
    override suspend fun nextQuickDraw(chatId: String, gameId: String): DrawReply = error("Not used")
    override suspend fun startQuickDraw(chatId: String, gameId: String): DrawReply = error("Not used")
    override suspend fun leaveQuickDraw(chatId: String, gameId: String): DrawReply = error("Not used")
    override fun observeStrokes(chatId: String, gameId: String, round: Int): Flow<Reading<List<StrokePart>>> = error("Not used")
    override fun observeWrongGuesses(chatId: String, gameId: String, round: Int): Flow<Reading<List<WrongGuess>>> = error("Not used")
    override fun observeDrafts(chatId: String, gameId: String, round: Int): Flow<Reading<List<GuessDraft>>> = emptyFlow()
    override fun setDraft(chatId: String, gameId: String, uid: String, round: Int, text: String?): Unit = Unit
    override fun sendStroke(chatId: String, gameId: String, part: StrokePart): Unit = error("Not used")
    override fun eraseStrokes(chatId: String, gameId: String, parts: List<StrokePart>): Unit = error("Not used")
    override fun setWatching(chatId: String, gameId: String, uid: String, isWatching: Boolean): Unit = error("Not used")
}
