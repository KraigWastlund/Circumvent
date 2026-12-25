package com.ktw.circumvent

import com.ktw.circumvent.model.Gem
import com.ktw.circumvent.model.GemAction
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.GemBoard
import com.ktw.circumvent.model.GemGame
import com.ktw.circumvent.model.GemMove
import com.ktw.circumvent.model.allows
import com.ktw.circumvent.model.firstMove
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Whole games as the server plays them, which its own tests and the iPhone's use too. */
internal object GemExamples {
    private val file = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "firebase/tests/gemBlitz.json") }.first { it.exists() }
    private val all = JSONObject(file.readText())
    val games = objects(all.getJSONArray("games"))
    val reshuffles = objects(all.getJSONArray("reshuffles"))

    fun objects(array: JSONArray): List<JSONObject> = List(array.length()) { array.getJSONObject(it) }
    fun numbers(array: JSONArray): List<Int> = List(array.length()) { array.getInt(it) }
}

class GemGameTest {
    private fun board(json: JSONObject, name: String): GemBoard = GemExamples.numbers(json.getJSONArray(name)).map(::Gem)

    private fun check(example: JSONObject, game: GemGame) {
        assertEquals(board(example, "start"), game.board)
        val moves = GemExamples.numbers(example.getJSONArray("moves"))
        assertEquals(GemBlitz.MOVES_PER_GAME, moves.size)
        moves.zip(GemExamples.objects(example.getJSONArray("turns"))).forEachIndexed { index, (code, expected) ->
            val move = GemMove.of(code)!!
            assertEquals(code, move.code)
            val turn = game.play(move)!!
            assertEquals("score after move $index", expected.getInt("score"), game.score)
            assertEquals("cascades of move $index", expected.getInt("cascades"), turn.steps.size)
            assertEquals("board after move $index", board(expected, "board"), game.board)
            checkFalls(turn.swapped, turn.steps.map { Triple(it.cleared - it.specials.keys, it.falls, it.board) to it.specials })
        }
    }

    /** Every gem that fell is where the falls say it came from. */
    private fun checkFalls(start: GemBoard, steps: List<Pair<Triple<Set<Int>, List<Int>, GemBoard>, Map<Int, Gem>>>) {
        var before = start
        for ((step, specials) in steps) {
            val (gone, falls, after) = step
            val kept = mutableSetOf<Int>()
            after.forEachIndexed { cell, gem ->
                val from = cell - falls[cell] * GemBlitz.BOARD_SIZE
                if (from >= 0) {
                    assertTrue(from !in gone)
                    assertEquals(specials[from] ?: before[from], gem)
                    kept += from
                }
            }
            assertEquals(before.indices.toSet() - gone, kept)
            before = after
        }
    }

    @Test
    fun playsLikeTheServer() {
        assertTrue(GemExamples.games.size >= 6)
        for (example in GemExamples.games) check(example, GemGame(example.getLong("seed")))
    }

    @Test
    fun dealsAgainWhenThereIsNoMoveLeft() {
        for (example in GemExamples.reshuffles) {
            check(example, GemGame(example.getLong("seed"), board(example, "start")))
            val first = GemGame(example.getLong("seed"), board(example, "start"))
                .play(GemMove.of(example.getJSONArray("moves").getInt(0))!!)!!
            val last = first.steps.last().board
            assertNull(last.firstMove())
            assertEquals(last.map { it.code }.sorted(), first.reshuffled!!.map { it.code }.sorted())
        }
    }

    @Test
    fun aSwapThatMatchesNothingChangesNothing() {
        val game = GemGame(1)
        val start = game.board
        val refused = (0..127).mapNotNull(GemMove::of).first { !start.allows(it) }
        assertNull(game.play(refused))
        assertEquals(start, game.board)
        assertEquals(0, game.score)
    }

    @Test
    fun onlyNeighborsSwap() {
        assertEquals(GemMove(0, 1), GemMove.between(1, 0))
        assertEquals(GemMove(0, 8), GemMove.between(0, 8))
        assertNull(GemMove.between(7, 8))
        assertNull(GemMove.between(0, 9))
        assertNull(GemMove.between(3, 3))
        assertNull(GemMove.between(63, 64))
        assertNull(GemMove.of(-1))
        assertNull(GemMove.of(14))
        assertNull(GemMove.of(113))
        assertNull(GemMove.of(128))
        assertEquals(112, (0..127).count { GemMove.of(it) != null })
    }

    /** Gems without any match, for a few special ones to be put in. */
    private fun quiet() = MutableList(64) { Gem((it % 8 + 2 * (it / 8)) % 6) }

    @Test
    fun twoColorBombsClearTheBoard() {
        val board = quiet()
        board[27] = Gem.COLOR_BOMB
        board[28] = Gem.COLOR_BOMB
        val turn = GemGame(5, board).play(GemMove(27, 28))!!
        assertEquals(64, turn.steps.first().cleared.size)
        assertEquals(1280, turn.steps.first().points)
    }

    @Test
    fun aColorBombTakesTheColorItIsSwappedWith() {
        val board = quiet()
        board[27] = Gem.COLOR_BOMB
        val color = board[28].color
        val turn = GemGame(5, board).play(GemMove(27, 28))!!
        val expected = turn.swapped.indices.filter { turn.swapped[it].color == color }.toSet() + 28
        assertEquals(expected, turn.steps.first().cleared)
    }

    @Test
    fun fourInARowLeavesAStripedGem() {
        val board = quiet()
        // Red, red, _, red with a red one under the gap.
        val red = Gem(0)
        listOf(0, 1, 3, 10).forEach { board[it] = red }
        board[2] = Gem(1)
        val turn = GemGame(5, board).play(GemMove(2, 10))
        assertNotNull(turn)
        assertEquals(Gem(0, GemAction.CLEARS_ROW), turn!!.steps.first().specials[2])
        assertEquals(1, turn.steps.first().cleared.intersect(setOf(2)).size)
    }
}
