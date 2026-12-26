package com.ktw.circumvent.model

/**
 * The names and limits of 2048 Sprint: everyone in a chat plays the same game of 2048, with the
 * same new tiles in the same order, and has 3 minutes for it. The rules are in [SprintGame].
 */
object Sprint2048 {
    /** `kind` of such a game. */
    const val KIND = "sprint2048"
    const val NAME = "2048 Sprint"
    const val BOARD_SIZE = 4
    const val MINUTES = 3

    /** The game is over after this many. Nobody swipes that fast; it only keeps a made-up game short. */
    const val MAX_MOVES = 2000
}

/** The reply to Play: what the new tiles come from, or the result of someone who has played. */
sealed interface SprintEntry {
    /** @param msLeft The time runs on while the app is closed, so this can be less than 3 minutes, or 0. */
    data class Start(val seed: Long, val msLeft: Long) : SprintEntry

    /** The score as the server counted it. It never changes after that. */
    data class Played(val score: Int, val results: SprintResults, val isFinished: Boolean) : SprintEntry
}

/** A move: the side the tiles slide to. The server gets its place in this list. */
enum class Slide {
    UP, RIGHT, DOWN, LEFT;

    /** The cells of each row or column, beginning at the side the tiles slide to. */
    internal val lines: List<List<Int>>
        get() = List(SIZE) { line ->
            List(SIZE) { place ->
                when (this) {
                    UP -> place * SIZE + line
                    RIGHT -> line * SIZE + (SIZE - 1 - place)
                    DOWN -> (SIZE - 1 - place) * SIZE + line
                    LEFT -> line * SIZE + place
                }
            }
        }
}

private const val SIZE = Sprint2048.BOARD_SIZE

/** 16 tiles, row by row from the top left. 0 is an empty place. */
typealias SprintBoard = List<Int>

/** The way of one tile in a move. Two that merge have the same [to], and [value] is still their own. */
data class TileSlide(val from: Int, val to: Int, val value: Int)

/** All that a move does, for the screen to show. */
data class SprintTurn(
    /** Every tile there was, also those that stay where they are. */
    val slides: List<TileSlide>,
    /** Where two tiles became one. */
    val merged: Set<Int>,
    /** Where the new tile is. */
    val added: Int,
    val points: Int,
    /** With the new tile. */
    val board: SprintBoard,
)

/** The board after a move, before the new tile. A tile that came from two doesn't merge again. */
private class Slid(board: SprintBoard, move: Slide) {
    val board = IntArray(SIZE * SIZE)
    val slides = mutableListOf<TileSlide>()
    val merged = mutableSetOf<Int>()
    var points = 0
        private set

    init {
        for (cells in move.lines) {
            val tiles = cells.filter { board[it] > 0 }
            var next = 0
            var place = 0
            while (next < tiles.size) {
                val value = board[tiles[next]]
                val to = cells[place++]
                slides += TileSlide(tiles[next++], to, value)
                if (next < tiles.size && board[tiles[next]] == value) {
                    slides += TileSlide(tiles[next++], to, value)
                    merged += to
                    points += value * 2
                    this.board[to] = value * 2
                } else {
                    this.board[to] = value
                }
            }
        }
    }

    /** Whether the move does something: a tile slides or merges. */
    val isMove: Boolean get() = slides.any { it.from != it.to }
}

/**
 * A game of 2048 Sprint on this phone. The server plays the moves again, and that score counts. So
 * all of this, down to the order in which random numbers are used, has to be the same as in
 * `firebase/functions/src/sprint2048.ts`. Both are tested with `firebase/tests/sprint2048.json`.
 */
class SprintGame(seed: Long, board: SprintBoard? = null) {
    private val random = GemRandom(seed.toInt())
    var board: SprintBoard = board ?: List(SIZE * SIZE) { 0 }.withTile().first.withTile().first
        private set
    var score = 0
        private set
    var moveCount = 0
        private set

    val topTile: Int get() = board.max()
    val isOver: Boolean get() = moveCount >= Sprint2048.MAX_MOVES || Slide.entries.none { Slid(board, it).isMove }

    /** Makes a move and adds the new tile. Null, with nothing changed, when it does nothing or the game is over. */
    fun play(move: Slide): SprintTurn? {
        if (moveCount >= Sprint2048.MAX_MOVES) return null
        val slid = Slid(board, move)
        if (!slid.isMove) return null
        val (next, added) = slid.board.asList().withTile()
        board = next
        score += slid.points
        moveCount++
        return SprintTurn(slid.slides, slid.merged, added, slid.points, next)
    }

    /**
     * Always takes two random numbers, first for the place and then for the tile. So the tenth new
     * tile, for one, is the same for everyone, whatever they played.
     */
    private fun SprintBoard.withTile(): Pair<SprintBoard, Int> {
        val empty = indices.filter { this[it] == 0 }
        val cell = empty[random.next(empty.size)]
        val tile = if (random.next(FOUR_IN) == 0) 4 else 2
        return mapIndexed { index, old -> if (index == cell) tile else old } to cell
    }

    private companion object {
        /** One new tile in this many is a 4; the others are a 2. */
        const val FOUR_IN = 10
    }
}
