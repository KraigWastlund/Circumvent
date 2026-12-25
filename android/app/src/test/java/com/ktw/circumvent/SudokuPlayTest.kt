package com.ktw.circumvent

import com.ktw.circumvent.data.DraftStorage
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.SudokuBoards
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.SudokuEntry
import com.ktw.circumvent.model.SudokuGame
import com.ktw.circumvent.model.SudokuMini
import com.ktw.circumvent.model.SudokuResults
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.GameCardState
import com.ktw.circumvent.ui.SudokuContent
import com.ktw.circumvent.ui.SudokuPlay
import com.ktw.circumvent.ui.SudokuSession.Phase
import com.ktw.circumvent.ui.SudokuTexts
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** The puzzle of the contract, and what the tests need to know about it. */
internal object SudokuExample {
    val puzzle = SudokuMini.digits(GameContract.sudoku("newResults")["puzzle"] as String)!!
    val solution = SudokuMini.digits(GameContract.sudoku("newResults")["solution"] as String)!!
    val game = SudokuGame.of(puzzle)!!
    val empty = puzzle.indices.filter { puzzle[it] == 0 }

    fun wrong(cell: Int): Int = (1..6).first { it != solution[cell] }
}

private class SudokuStorage : DraftStorage {
    val entries = mutableMapOf<String, String>()
    override fun keys() = entries.keys.toSet()
    override fun get(key: String) = entries[key]
    override fun set(key: String, value: String?) {
        if (value == null) entries.remove(key) else entries[key] = value
    }
}

/** A server with that puzzle, played by "ann". */
private class FakeSudoku(private val now: () -> Long) : FakeGameSource() {
    val game = MutableStateFlow(ChatGame(playerIds = listOf("ben"), playedIds = listOf("ben")))
    var results = SudokuResults(SudokuExample.solution, SudokuExample.puzzle, mapOf("ben" to 100), mapOf("ben" to 0), mapOf("ben" to 0))
    var startedAt: Long? = null
    var joins = 0
    val sent = mutableListOf<Triple<List<Int>, Int, Int>>()
    var failure: GameException? = null

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> =
        game.map { Reading.Value(it, fromCache = false) }

    override fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>> =
        game.map { Reading.Value(results, fromCache = false) }

    private fun seconds() = ((now() - startedAt!!) / 1000).toInt()

    override suspend fun joinSudoku(chatId: String, gameId: String): SudokuEntry {
        joins++
        failure?.let { throw it }
        if ("ann" in game.value.playedIds) return SudokuEntry.Played(results, game.value.isFinished)
        startedAt = startedAt ?: now()
        game.value = game.value.let { it.copy(playerIds = (it.playerIds + "ann").distinct()) }
        return SudokuEntry.Start(SudokuExample.puzzle, seconds())
    }

    override suspend fun submitSudoku(chatId: String, gameId: String, board: List<Int>, mistakes: Int, hints: Int): SudokuEntry.Played {
        sent += Triple(board, mistakes, hints)
        failure?.let { throw it }
        assertEquals(SudokuExample.solution, board)
        results = results.copy(
            seconds = results.seconds + ("ann" to seconds() + 10 * (mistakes + hints)),
            mistakes = results.mistakes + ("ann" to mistakes),
            hints = results.hints + ("ann" to hints),
        )
        game.value = game.value.let { it.copy(playedIds = it.playedIds + "ann") }
        return SudokuEntry.Played(results, game.value.isFinished)
    }
}

class SudokuGameTest {
    private val fresh = SudokuExample.game
    private val cell = SudokuExample.empty.first()
    private val right = SudokuExample.solution[cell]
    private val wrong = SudokuExample.wrong(cell)

    @Test
    fun findsTheSolution() {
        assertEquals(SudokuExample.solution, SudokuMini.solve(SudokuExample.puzzle))
        assertNull(SudokuGame.of(listOf(1, 1) + List(34) { 0 }))
        // A cell shares its row and column with 5 others each, and its box with 2 more.
        assertTrue((0 until 36).all { SudokuMini.peers(it).size == 12 })
        assertEquals(setOf(0, 1, 2, 3, 4, 5, 13, 19, 25, 31, 6, 8, 7) - 1, SudokuMini.peers(1))
    }

    @Test
    fun aWrongDigitCostsTimeAndCanBeReplaced() {
        val game = fresh.entering(cell, wrong)
        assertTrue(game.isWrong(cell))
        assertEquals(10, game.penalty)
        // The same one again takes it away, for free.
        assertEquals(0, game.entering(cell, wrong).digits[cell])
        assertEquals(1, game.entering(cell, wrong).mistakes)
        val fixed = game.entering(cell, right)
        assertFalse(fixed.isWrong(cell))
        assertEquals(10, fixed.penalty)
        assertEquals(fixed, fixed.entering(cell, wrong))
        assertEquals(fixed, fixed.erasing(cell))
    }

    @Test
    fun theDigitsFromTheStartStay() {
        val given = SudokuExample.puzzle.indexOfFirst { it != 0 }
        assertEquals(fresh, fresh.entering(given, 1).noting(given, 1).erasing(given).hinting(given))
    }

    @Test
    fun notes() {
        val peer = SudokuExample.empty.first { it in SudokuMini.peers(cell) }
        val noted = fresh.noting(cell, wrong).noting(cell, right).noting(peer, right)
        assertEquals(setOf(wrong, right), noted.notes[cell])
        assertEquals(setOf(right), noted.noting(cell, wrong).notes[cell])
        assertEquals(0, noted.penalty)
        // Only a right digit clears the notes it rules out.
        assertEquals(setOf(right), noted.entering(cell, wrong).notes[peer])
        val entered = noted.entering(cell, right)
        assertTrue(entered.notes[peer].isEmpty())
        assertEquals(setOf(right), entered.undoing().notes[peer])
        // Erasing a digit brings back the notes below it; a second time erases those too.
        val erased = noted.entering(cell, wrong).erasing(cell)
        assertEquals(setOf(wrong, right), erased.notes[cell])
        assertTrue(erased.erasing(cell).notes[cell].isEmpty())
        assertFalse(erased.erasing(cell).canErase(cell))
    }

    @Test
    fun undoGivesNoTimeBackAndKeepsHints() {
        val hinted = SudokuExample.empty[1]
        val game = fresh.entering(cell, wrong).hinting(hinted).entering(cell, right)
        assertEquals(20, game.penalty)
        val undone = generateSequence(game) { if (it.canUndo) it.undoing() else null }.last()
        assertEquals(fresh.digits.toMutableList().also { it[hinted] = SudokuExample.solution[hinted] }, undone.digits)
        assertEquals(20, undone.penalty)
        assertFalse(undone.isOpen(hinted))
        assertEquals(undone, undone.undoing())
    }

    @Test
    fun solved() {
        val game = SudokuExample.empty.fold(fresh) { game, cell ->
            assertFalse(game.isSolved)
            game.entering(cell, SudokuExample.solution[cell])
        }
        assertTrue(game.isSolved)
        assertTrue((1..6).all(game::isComplete))
        assertEquals(0, game.penalty)
        assertFalse(fresh.isComplete(right))
    }

    @Test
    fun spokenCells() {
        assertEquals("Row 1, column 1, 4", SudokuTexts.spoken(fresh, 0))
        val (row, column) = cell / 6 + 1 to cell % 6 + 1
        assertEquals("Row $row, column $column, empty", SudokuTexts.spoken(fresh, cell))
        assertEquals("Row $row, column $column, empty, notes 2 5", SudokuTexts.spoken(fresh.noting(cell, 5).noting(cell, 2), cell))
        assertEquals("Row $row, column $column, $wrong, wrong", SudokuTexts.spoken(fresh.entering(cell, wrong), cell))
    }

    @Test
    fun savedBoards() {
        val storage = SudokuStorage()
        val boards = SudokuBoards(storage)
        val game = fresh.noting(cell, 3).noting(cell, 1).entering(SudokuExample.empty[1], SudokuExample.wrong(SudokuExample.empty[1]))
            .hinting(SudokuExample.empty[2])
        assertSame(fresh, boards.load("ann", "game1", fresh))
        boards.save("ann", "game1", game)
        boards.save("ben", "game1", fresh)
        // Everything but what Undo needs.
        assertEquals(game.copy(earlier = emptyList()), boards.load("ann", "game1", fresh))
        boards.keepOnly("ann")
        assertEquals(setOf("ann/game1"), storage.keys())
        for (broken in listOf("", ";;;", "123;;0;", "${"1".repeat(36)};${",".repeat(35)};0;", "${fresh.digits.joinToString("")};x;0;")) {
            storage.entries["ann/game1"] = broken
            assertSame(broken, fresh, boards.load("ann", "game1", fresh))
        }
        boards.keepOnly(null)
        assertTrue(storage.entries.isEmpty())
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class SudokuPlayTest {
    private val storage = SudokuStorage()

    private fun TestScope.server() = FakeSudoku { currentTime }

    private fun TestScope.open(server: FakeSudoku, today: TodaysGame? = null): SudokuPlay {
        val games = ChatGames("chat1", "ann", backgroundScope, server, sudokuBoards = { SudokuBoards(storage) })
        return SudokuPlay("game1", games, SudokuBoards(storage), today) { currentTime }.also { runCurrent() }
    }

    private fun content(play: SudokuPlay) = SudokuContent.of(play.session, play.followed.value, "ann") { it }

    private fun board(play: SudokuPlay) = content(play) as SudokuContent.Board

    private fun TestScope.pass(millis: Long) {
        advanceTimeBy(millis)
        runCurrent()
    }

    private fun TestScope.start(play: SudokuPlay) {
        play.play()
        runCurrent()
    }

    private fun fill(play: SudokuPlay, cells: List<Int> = SudokuExample.empty) = cells.forEach {
        play.select(it)
        play.enter(SudokuExample.solution[it])
    }

    @Test
    fun fromPlayToTheResults() = runTest {
        val server = server()
        val play = open(server)
        assertEquals(0, server.joins)
        assertTrue((content(play) as SudokuContent.Ready).canPlay)
        start(play)
        assertFalse(board(play).canEnter)
        // Nothing is selected.
        play.enter(1)
        play.hint()
        assertFalse(board(play).canUndo)

        val (first, second) = SudokuExample.empty
        play.select(first)
        assertTrue(board(play).canEnter)
        play.enter(SudokuExample.wrong(first))
        assertEquals("${SudokuExample.wrong(first)} is wrong: +10 seconds", board(play).message)
        assertEquals(10, board(play).seconds)
        play.select(second)
        play.hint()
        assertEquals("Hint: +10 seconds", board(play).message)
        assertFalse(board(play).canEnter)
        pass(5_000)
        assertEquals(25, board(play).seconds)
        fill(play)
        assertTrue(board(play).isSolved)
        runCurrent()
        // At once, while the full board still shows.
        assertEquals(listOf(Triple(SudokuExample.solution, 1, 1)), server.sent)
        assertEquals(Phase.SENDING, play.session.phase)
        play.undo()
        assertTrue(board(play).isSolved)
        pass(1_000)
        val results = content(play) as SudokuContent.Results
        assertEquals("You solved it in 0:25", results.own)
        assertEquals("1 mistake, 1 hint", results.ownDetail)
        assertEquals("2 people have played. The winner shows here when the game ends.", results.status)
        assertEquals(listOf("ann", "ben"), results.scores.map { it.uid })
        assertFalse(results.scores.any { it.isWinner })
        assertEquals(SudokuExample.solution, results.solution.digits)
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun notesAndUndo() = runTest {
        val play = open(server())
        start(play)
        val cell = SudokuExample.empty.first()
        play.select(cell)
        play.toggleNotes()
        play.enter(2)
        play.enter(3)
        assertEquals(setOf(2, 3), board(play).game.notes[cell])
        assertTrue(board(play).canErase)
        play.undo()
        assertEquals(setOf(2), board(play).game.notes[cell])
        play.erase()
        assertFalse(board(play).canErase)
        play.toggleNotes()
        assertFalse(board(play).isNoting)
        assertEquals(0, board(play).seconds)
    }

    @Test
    fun goesOnWhereItWasLeft() = runTest {
        val server = server()
        val play = open(server)
        start(play)
        val (first, second) = SudokuExample.empty
        play.select(first)
        play.enter(SudokuExample.wrong(first))
        play.stop()
        pass(60_000)
        val again = open(server)
        assertTrue(board(again).game.isWrong(first))
        assertEquals(70, board(again).seconds)
        pass(2_000)
        assertEquals(72, board(again).seconds)
        // A closed screen counts no further.
        assertEquals(0, play.session.seconds)
        fill(again, listOf(second))
        assertEquals(SudokuExample.solution[second], board(again).game.digits[second])
    }

    @Test
    fun aBoardThatWasNotSentIsSentAgain() = runTest {
        val server = server()
        val play = open(server)
        start(play)
        server.failure = GameException(null, "Offline")
        fill(play)
        runCurrent()
        assertEquals(SudokuContent.SendFailed("Offline"), content(play))
        play.stop()
        // Also when the app was closed.
        val again = open(server)
        assertEquals("Offline", (content(again) as SudokuContent.Ready).problem)
        server.failure = null
        pass(30_000)
        again.play()
        pass(1_000)
        assertEquals("You solved it in 0:30", (content(again) as SudokuContent.Results).own)

        play.retry()
        pass(1_000)
        assertEquals(Phase.RESULTS, play.session.phase)
    }

    @Test
    fun theGameEndsOrIsDeletedMeanwhile() = runTest {
        val server = server()
        val play = open(server)
        start(play)
        server.failure = GameException(Reason.ENDED)
        fill(play)
        runCurrent()
        assertEquals("This game ended before you were done, so you're not in the scores.", play.session.notice)
        assertTrue(storage.entries.isEmpty())
        server.failure = GameException(Reason.DELETED)
        assertEquals(SudokuContent.Message("This game was deleted."), content(open(server)))
    }

    @Test
    fun todaysGame() = runTest {
        val server = server()
        assertEquals("Today's Sudoku Mini is already in this chat.", (content(open(server, TodaysGame.STARTED)) as SudokuContent.Ready).notice)
        server.game.value = ChatGame(playerIds = listOf("ben"), playedIds = listOf("ben"), isFinished = true)
        val results = content(open(server, TodaysGame.PLAYED)) as SudokuContent.Results
        assertEquals("Today's Sudoku Mini is already played — come back tomorrow.", results.notice)
        assertNull(results.own)
        assertEquals("ben won Sudoku Mini in 1:40", results.status)
    }

    private fun results(vararg seconds: Pair<String, Int>, mistakes: Map<String, Int> = emptyMap(), hints: Map<String, Int> = emptyMap()) =
        SudokuResults(SudokuExample.solution, SudokuExample.puzzle, mapOf(*seconds), mistakes, hints)

    @Test
    fun card() {
        fun card(game: ChatGame, results: GameResults? = null) =
            GameCardState.of(GameKind.SudokuGame, FollowedGame(game, results), "ann") { it.replaceFirstChar(Char::uppercase) }
        val times = results("ann" to 115, "ben" to 140, mistakes = mapOf("ann" to 1), hints = mapOf("ann" to 2))
        assertEquals("Continue", card(ChatGame(playerIds = listOf("ann"))).action)
        // No times before the game has ended.
        assertTrue(card(ChatGame(playerIds = listOf("ann", "ben"), playedIds = listOf("ann")), times).scores.isEmpty())
        val ended = card(ChatGame(isFinished = true, playedIds = listOf("ben", "ann")), times)
        assertEquals(GameContract.sudoku("resultTexts")["one"], ended.status)
        assertEquals(listOf("1:55", "2:20"), ended.scores.map { it.points })
        assertEquals(listOf("1 mistake, 2 hints", "No mistakes"), ended.scores.map { it.detail })
        assertEquals("Ann, 1 minute 55 seconds, 1 mistake, 2 hints, winner", ended.scores.first().spoken)
    }

    @Test
    fun texts() {
        val texts = GameContract.sudoku("resultTexts")
        fun result(seconds: Int, vararg names: String) =
            SudokuTexts.result(SudokuTexts.scores(names.toList(), results(*names.map { it to seconds }.toTypedArray())) { it })
        assertEquals(texts["two"], result(115, "Ann", "Ben"))
        assertEquals(texts["three"], result(7209, "Ann", "Ben", "Cat"))
        assertEquals("Nobody played this game", result(0))
    }
}
