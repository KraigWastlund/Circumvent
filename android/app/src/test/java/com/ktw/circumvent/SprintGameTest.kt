package com.ktw.circumvent

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.luminance
import com.ktw.circumvent.model.Slide
import com.ktw.circumvent.model.Sprint2048
import com.ktw.circumvent.model.SprintGame
import com.ktw.circumvent.model.SprintTurn
import com.ktw.circumvent.ui.SprintTexts
import com.ktw.circumvent.ui.slideTowards
import com.ktw.circumvent.ui.tileColors
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Whole games as the server plays them, which its own tests use too. */
internal object SprintExamples {
    private val file = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "firebase/tests/sprint2048.json") }.first { it.exists() }
    private val all = JSONObject(file.readText())
    val games = GemExamples.objects(all.getJSONArray("games"))
    val singles = GemExamples.objects(all.getJSONArray("singles"))

    fun moves(game: JSONObject): List<Slide> = GemExamples.numbers(game.getJSONArray("moves")).map { Slide.entries[it] }
}

class SprintGameTest {
    private fun numbers(json: JSONObject, name: String) = GemExamples.numbers(json.getJSONArray(name))

    /** What the screen shows has to end at the board. */
    private fun checkTurn(before: List<Int>, turn: SprintTurn) {
        assertEquals(before.indices.filter { before[it] > 0 }, turn.slides.map { it.from }.sorted())
        assertTrue(turn.slides.all { it.value == before[it.from] })
        val landed = turn.slides.groupBy({ it.to }, { it.value })
        assertEquals(turn.merged, landed.filterValues { it.size == 2 }.keys)
        val expected = List(16) { landed[it]?.sum() ?: if (it == turn.added) turn.board[it] else 0 }
        assertEquals(expected, turn.board)
        assertFalse(turn.added in landed)
    }

    @Test
    fun playsLikeTheServer() {
        assertTrue(SprintExamples.games.isNotEmpty())
        for (example in SprintExamples.games) {
            val game = SprintGame(example.getLong("seed"))
            assertEquals(numbers(example, "start"), game.board)
            SprintExamples.moves(example).zip(GemExamples.objects(example.getJSONArray("turns"))).forEach { (move, expected) ->
                assertFalse(game.isOver)
                val before = game.board
                checkTurn(before, game.play(move)!!)
                assertEquals(expected.getInt("score"), game.score)
                assertEquals(numbers(expected, "board"), game.board)
            }
            assertTrue(game.isOver)
            assertEquals(example.getInt("topTile"), game.topTile)
        }
    }

    @Test
    fun singleMoves() {
        for (example in SprintExamples.singles) {
            val about = example.getString("about")
            val start = numbers(example, "start")
            val game = SprintGame(example.getLong("seed"), start)
            val turn = game.play(Slide.entries[example.getInt("move")])!!
            checkTurn(start, turn)
            assertEquals(about, numbers(example, "board"), game.board)
            assertEquals(about, example.getInt("score"), game.score)
            assertEquals(about, game.score, turn.points)
        }
    }

    @Test
    fun aMoveThatDoesNothingChangesNothing() {
        val board = listOf(2, 4) + List(14) { 0 }
        val game = SprintGame(1, board)
        assertNull(game.play(Slide.UP))
        assertNull(game.play(Slide.LEFT))
        assertEquals(listOf(board, 0, 0), listOf(game.board, game.score, game.moveCount))
        assertFalse(game.isOver)
    }

    @Test
    fun swipes() {
        assertNull(slideTowards(Offset(20f, -23f), 24f))
        assertEquals(Slide.RIGHT, slideTowards(Offset(24f, 10f), 24f))
        assertEquals(Slide.LEFT, slideTowards(Offset(-30f, 10f), 24f))
        assertEquals(Slide.UP, slideTowards(Offset(5f, -30f), 24f))
        assertEquals(Slide.DOWN, slideTowards(Offset(-5f, 30f), 24f))
    }

    @Test
    fun numbersCanBeReadOnEveryTile() {
        for (power in 1..17) {
            val (fill, letter) = tileColors(1 shl power)
            val (light, dark) = listOf(fill.luminance(), letter.luminance()).sortedDescending()
            assertTrue("${1 shl power}", (light + 0.05f) / (dark + 0.05f) >= 3.5f)
        }
    }

    @Test
    fun spokenBoard() {
        val board = listOf(2, 0, 4, 8) + List(12) { 0 }
        assertTrue(SprintTexts.spoken(board).startsWith("Row 1: 2, empty, 4, 8. Row 2: empty, "))
        assertEquals(Sprint2048.BOARD_SIZE, SprintTexts.spoken(board).split("Row").size - 1)
    }
}
