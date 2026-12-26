package com.ktw.circumvent.model

import kotlin.math.abs

/**
 * The rules of Word Hunt: everyone in a chat gets the same 4 by 4 letters and 90 seconds to find
 * words in them. Keep them the same as `wordHunt.ts`, which looks up every word again.
 */
object WordHunt {
    /** `kind` of such a game. */
    const val KIND = "wordHunt"
    const val NAME = "Word Rush"
    const val GRID_SIZE = 4
    const val SECONDS = 90
    const val MIN_WORD_LENGTH = 3

    /** For words of 3, 4, 5, 6 and 7 letters, and for all longer ones. */
    private val POINTS = listOf(100, 400, 800, 1400, 1800, 2200)

    fun points(word: String): Int =
        if (word.length < MIN_WORD_LENGTH) 0 else POINTS[(word.length - MIN_WORD_LENGTH).coerceAtMost(POINTS.lastIndex)]

    fun score(words: List<String>): Int = words.sumOf(::points)
}

/** The 16 tiles, row by row from the top left: a lowercase letter each, or "qu". */
data class HuntGrid(val tiles: List<String>) {
    /** Next to each other: across, down or diagonally. */
    fun areNeighbors(tile: Int, other: Int): Boolean =
        tile != other &&
            abs(tile / WordHunt.GRID_SIZE - other / WordHunt.GRID_SIZE) <= 1 &&
            abs(tile % WordHunt.GRID_SIZE - other % WordHunt.GRID_SIZE) <= 1

    fun spell(path: List<Int>): String = path.joinToString("") { tiles[it] }

    /** The path after the finger gets to a tile. Going back to the tile before the last one takes the last one away. */
    fun extended(path: List<Int>, tile: Int): List<Int> = when {
        path.isEmpty() -> listOf(tile)
        path.size > 1 && tile == path[path.size - 2] -> path.dropLast(1)
        tile in path || !areNeighbors(path.last(), tile) -> path
        else -> path + tile
    }

    /** Whether a word goes from tile to neighboring tile, using none twice. */
    fun has(word: String): Boolean {
        fun goesOn(tile: Int, at: Int, used: Int): Boolean {
            if (used and (1 shl tile) != 0 || !word.startsWith(tiles[tile], at)) return false
            val next = at + tiles[tile].length
            return next == word.length ||
                tiles.indices.any { areNeighbors(tile, it) && goesOn(it, next, used or (1 shl tile)) }
        }
        return word.isNotEmpty() && tiles.indices.any { goesOn(it, 0, 0) }
    }

    /** Those of the dictionary's words that are in here. */
    fun wordsIn(dictionary: Sequence<String>): Set<String> {
        val letters = letters(tiles.joinToString(""))
        // Checking the letters first leaves out nearly all words at once.
        return dictionary.filter { letters(it) and letters.inv() == 0 && has(it) }.toSet()
    }

    private fun letters(text: String): Int = text.fold(0) { letters, letter -> letters or (1 shl (letter - 'a')) }
}

/** The reply to Play: the grid, or the result of someone who has played. */
sealed interface WordHuntEntry {
    /** @param msLeft The time runs on while the app is closed, so this can be less than the 90 seconds, or 0. */
    data class Start(val grid: HuntGrid, val msLeft: Long) : WordHuntEntry

    /** @param words Those that counted, in the order they were found. */
    data class Played(
        val score: Int,
        val words: List<String>,
        val results: WordHuntResults,
        val isFinished: Boolean,
    ) : WordHuntEntry
}
