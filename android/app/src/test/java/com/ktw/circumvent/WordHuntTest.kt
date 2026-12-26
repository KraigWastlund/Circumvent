package com.ktw.circumvent

import androidx.compose.ui.geometry.Offset
import com.ktw.circumvent.model.HuntGrid
import com.ktw.circumvent.model.WordHunt
import com.ktw.circumvent.ui.HuntTrace
import com.ktw.circumvent.ui.tileAt
import com.ktw.circumvent.ui.tilesBetween
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The grids the server's own tests use too, and the dictionary the app comes with. */
internal object HuntExamples {
    private val firebase = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "firebase") }.first { File(it, "tests/wordHunt.json").exists() }

    fun <T> dictionary(use: (Sequence<String>) -> T): T =
        File(firebase, "functions/words/wordHunt.txt").bufferedReader().useLines(use)

    class Example(val grid: HuntGrid, val words: List<String>, val points: Int)

    val all = JSONObject(File(firebase, "tests/wordHunt.json").readText()).getJSONArray("grids").let { grids ->
        List(grids.length()) {
            val example = grids.getJSONObject(it)
            Example(HuntGrid(strings(example.getJSONArray("grid"))), strings(example.getJSONArray("words")), example.getInt("points"))
        }
    }

    private fun strings(array: JSONArray) = List(array.length(), array::getString)
}

class WordHuntTest {
    /**
     * s t  a r
     * e l  i n
     * d qu o g
     * e a  r t
     */
    private val grid = HuntExamples.all.first().grid

    @Test
    fun findsTheSameWordsAsTheServer() {
        for (example in HuntExamples.all) {
            val words = HuntExamples.dictionary(example.grid::wordsIn)
            assertEquals(example.words, words.toList())
            assertEquals(example.points, WordHunt.score(words.toList()))
        }
    }

    @Test
    fun wordsGoFromNeighborToNeighbor() {
        for (word in listOf("star", "tequila", "quilt", "ring")) assertTrue(word, grid.has(word))
        for (word in listOf("sat", "stats", "gate", "eqa", "")) assertFalse(word, grid.has(word))
        assertFalse(grid.areNeighbors(3, 4))
        assertTrue(grid.areNeighbors(0, 5))
    }

    @Test
    fun longerWordsAreWorthMore() {
        val words = listOf("at", "tan", "star", "quilt", "sequin", "tequila", "delating", "vanadates")
        assertEquals(listOf(0, 100, 400, 800, 1400, 1800, 2200, 2200), words.map(WordHunt::points))
    }

    @Test
    fun swiping() {
        val trace = HuntTrace(grid)
        trace.press(0)
        assertTrue(trace.moveTo(1))
        assertFalse(trace.moveTo(1))
        // Not a neighbor.
        assertFalse(trace.moveTo(3))
        assertTrue(trace.moveTo(2))
        assertTrue(trace.moveTo(6))
        // Back over the last one, then not over the first again.
        assertTrue(trace.moveTo(2))
        assertFalse(trace.moveTo(0))
        assertTrue(trace.moveTo(3))
        assertEquals("star", grid.spell(trace.path))
        assertEquals(listOf(0, 1, 2, 3), trace.release())
        assertTrue(trace.path.isEmpty())
    }

    @Test
    fun tapping() {
        val trace = HuntTrace(grid)
        for (tile in 0..3) assertNull(trace.tap(tile))
        assertEquals(listOf(0, 1, 2, 3), trace.path)
        assertEquals(listOf(0, 1, 2, 3), trace.tap(3))
        assertTrue(trace.path.isEmpty())
        // A tile somewhere else starts over.
        trace.tap(0)
        trace.tap(15)
        assertEquals(listOf(15), trace.path)
        // A swipe can go on from there.
        trace.press(14)
        trace.moveTo(13)
        assertEquals(listOf(15, 14, 13), trace.release())
    }

    @Test
    fun fingers() {
        // Tiles of 100.
        assertEquals(5, tileAt(Offset(150f, 150f), 400f, isDown = false))
        // The corner between four tiles.
        assertNull(tileAt(Offset(195f, 195f), 400f, isDown = false))
        assertEquals(5, tileAt(Offset(195f, 195f), 400f, isDown = true))
        assertEquals(15, tileAt(Offset(900f, 900f), 400f, isDown = true))
        // Straight across, and diagonally without the tiles beside it.
        assertEquals(listOf(0, 1, 2, 3), tilesBetween(Offset(50f, 50f), Offset(350f, 50f), 400f).distinct())
        assertEquals(listOf(0, 5, 10, 15), tilesBetween(Offset(50f, 50f), Offset(350f, 350f), 400f).distinct())
    }
}
