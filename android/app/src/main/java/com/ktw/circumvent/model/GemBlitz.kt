package com.ktw.circumvent.model

import java.util.Locale

/**
 * The names and limits of Gem Blitz: everyone in a chat plays the same board of gems, with 20
 * moves to score as much as they can. The rules are in [GemGame].
 */
object GemBlitz {
    /** `kind` of such a game. */
    const val KIND = "gemBlitz"
    const val NAME = "Gem Blitz"
    const val MOVES_PER_GAME = 20
    const val BOARD_SIZE = 8
    const val COLOR_COUNT = 6

    /** "4,520", as the server writes it in notifications. */
    fun number(score: Int): String = String.format(Locale.US, "%,d", score)

    /** Everyone with the most points, in the order they finished. Keep the same as `winnersOf` in `games.ts`. */
    fun winners(playedIds: List<String>, scores: Map<String, Int>): List<String> {
        val best = playedIds.mapNotNull { scores[it] }.maxOrNull() ?: return emptyList()
        return playedIds.filter { scores[it] == best }
    }
}

/** The reply to Play: what the board is made from, or the result of someone who has played. */
sealed interface GemBlitzEntry {
    data class Start(val seed: Long) : GemBlitzEntry

    /** The score as the server counted it. It never changes after that. */
    data class Played(val score: Int, val results: GemBlitzResults, val isFinished: Boolean) : GemBlitzEntry
}

/** What a gem does when it is cleared. The order is the one in `gemBlitz.ts`. */
enum class GemAction { PLAIN, CLEARS_ROW, CLEARS_COLUMN, BOMB, COLOR_BOMB }

/** One gem: its color (0 to 5) plus 8 times what it does. A color bomb has no color. */
@JvmInline
value class Gem(val code: Int) {
    constructor(color: Int, action: GemAction) : this(action.ordinal * 8 + color)

    /** -1 for a color bomb. */
    val color: Int get() = if (code >= COLOR_BOMB.code) -1 else code % 8
    val action: GemAction get() = GemAction.entries[code / 8]

    companion object {
        val COLOR_BOMB = Gem(GemAction.COLOR_BOMB.ordinal * 8)
    }
}

/** 64 gems, row by row from the top left. */
typealias GemBoard = List<Gem>

/** Swaps two neighbors. */
data class GemMove(val first: Int, val second: Int) {
    /** Twice the left or upper cell, plus 1 when the other is below it: how the server gets it. */
    val code: Int get() = first * 2 + if (second == first + 1) 0 else 1

    companion object {
        fun of(code: Int): GemMove? {
            val cell = code / 2
            return if (code < 0) null else between(cell, if (code % 2 == 0) cell + 1 else cell + GemBlitz.BOARD_SIZE)
        }

        /** Null when the cells aren't neighbors on the board. */
        fun between(one: Int, other: Int): GemMove? {
            val size = GemBlitz.BOARD_SIZE
            val first = minOf(one, other)
            val second = maxOf(one, other)
            if (first < 0 || second >= size * size) return null
            val areNeighbors = second - first == size || (second - first == 1 && first / size == second / size)
            return if (areNeighbors) GemMove(first, second) else null
        }
    }
}

/** One round of clearing gems. What falls into place after it can make the next one. */
data class GemStep(
    val cleared: Set<Int>,
    /** Special gems that the matches leave behind. */
    val specials: Map<Int, Gem>,
    val points: Int,
    /** Once everything has fallen. */
    val board: GemBoard,
    /** For every cell of [board], how many rows its gem fell. */
    val falls: List<Int>,
)

/** All that a move does, for the screen to show one after the other. */
data class GemTurn(
    /** With the two gems in each other's place, before anything is cleared. */
    val swapped: GemBoard,
    val steps: List<GemStep>,
    /** The gems in new places, when there was no move left to make. */
    val reshuffled: GemBoard?,
)

/**
 * A game of Gem Blitz on this phone. The server plays the moves again, and that score counts. So
 * all of this, down to the order in which random numbers are used, has to be the same as in
 * `firebase/functions/src/gemBlitz.ts`. Both are tested with `firebase/tests/gemBlitz.json`.
 */
class GemGame(seed: Long, board: GemBoard? = null) {
    var board: GemBoard = board ?: newBoard(GemRandom(seed.toInt()))
        private set
    var score = 0
        private set

    /** Only for new gems, so the first one that falls is the same for everyone, and so on. */
    private val refills = GemRandom(seed.toInt() xor 0x9e3779b9.toInt())
    private val shuffles = GemRandom(seed.toInt() xor 0x51ed270b)

    /** Makes a move and lets everything fall. Null, with nothing changed, when it isn't allowed. */
    fun play(move: GemMove): GemTurn? {
        if (!board.allows(move)) return null
        val swapped = board.swapping(move)
        board = swapped
        val steps = mutableListOf<GemStep>()
        val moved = listOf(move.first, move.second)
        var clearing = colorBombClearing(moved) ?: matchClearing(moved)
        while (clearing != null) {
            val step = clearAndRefill(clearing, cascade = steps.size + 1)
            steps += step
            score += step.points
            board = step.board
            clearing = matchClearing(emptyList())
        }
        val reshuffled = if (board.hasMove()) null else reshuffled(board, shuffles)
        if (reshuffled != null) board = reshuffled
        return GemTurn(swapped, steps, reshuffled)
    }

    private class Clearing(val cells: Set<Int>, val specials: Map<Int, Gem>)

    /** A color bomb clears the color it was swapped with; two of them clear the whole board. */
    private fun colorBombClearing(moved: List<Int>): Clearing? {
        val bombs = moved.filter { board[it] == Gem.COLOR_BOMB }
        if (bombs.isEmpty()) return null
        val other = moved.firstOrNull { it !in bombs }
        val targets = if (other == null) board.indices.toList() else bombs + board.cellsWith(board[other].color)
        return Clearing(board.withBlasts(targets, spent = bombs), emptyMap())
    }

    private fun matchClearing(moved: List<Int>): Clearing? {
        val groups = groups(board.runs())
        if (groups.isEmpty()) return null
        return Clearing(
            cells = board.withBlasts(groups.flatten().flatMap { it.cells }),
            specials = groups.mapNotNull { specialFrom(it, board, moved) }.toMap(),
        )
    }

    /** New gems come column by column from the left, and in a column from the bottom. */
    private fun clearAndRefill(clearing: Clearing, cascade: Int): GemStep {
        val result = board.toMutableList()
        val falls = MutableList(CELLS) { 0 }
        for (column in 0 until SIZE) {
            var target = SIZE - 1
            for (row in SIZE - 1 downTo 0) {
                val cell = row * SIZE + column
                val gem = clearing.specials[cell] ?: board[cell].takeIf { cell !in clearing.cells } ?: continue
                result[target * SIZE + column] = gem
                falls[target * SIZE + column] = target - row
                target--
            }
            // They wait above the board, one on top of the other.
            val missing = target + 1
            while (target >= 0) {
                result[target * SIZE + column] = Gem(refills.next(GemBlitz.COLOR_COUNT))
                falls[target * SIZE + column] = missing
                target--
            }
        }
        return GemStep(clearing.cells, clearing.specials, clearing.cells.size * POINTS_PER_GEM * cascade, result, falls)
    }

    private companion object {
        /** Times the cascade: 1 for the match itself, 2 for what falls into place after it, and so on. */
        const val POINTS_PER_GEM = 20
    }
}

private const val SIZE = GemBlitz.BOARD_SIZE
private const val CELLS = SIZE * SIZE

/** Mulberry32, which needs only 32-bit numbers and so is the same in every language. */
internal class GemRandom(private var state: Int) {
    /** A whole number from 0 up to, not including, [count]. */
    fun next(count: Int): Int {
        state += 0x6d2b79f5
        var mixed = (state xor (state ushr 15)) * (state or 1)
        mixed = (mixed + (mixed xor (mixed ushr 7)) * (mixed or 61)) xor mixed
        return Integer.remainderUnsigned(mixed xor (mixed ushr 14), count)
    }
}

/** Three or more gems of one color next to each other. */
private class Run(val cells: List<Int>, val isRow: Boolean)

/** Those in rows from the top, then those in columns from the left. */
private fun GemBoard.runs(): List<Run> = buildList {
    for (isRow in listOf(true, false)) {
        for (line in 0 until SIZE) {
            var start = 0
            fun cell(place: Int) = if (isRow) line * SIZE + place else place * SIZE + line
            for (place in 1..SIZE) {
                val color = this@runs[cell(start)].color
                if (place < SIZE && color >= 0 && this@runs[cell(place)].color == color) continue
                if (place - start >= 3) add(Run((start until place).map(::cell), isRow))
                start = place
            }
        }
    }
}

private fun GemBoard.swapping(move: GemMove): GemBoard = toMutableList().also {
    it[move.first] = this[move.second]
    it[move.second] = this[move.first]
}

/** Whether a move does something: it makes a match, or has a color bomb in it. */
fun GemBoard.allows(move: GemMove): Boolean =
    this[move.first] == Gem.COLOR_BOMB || this[move.second] == Gem.COLOR_BOMB || swapping(move).runs().isNotEmpty()

private fun GemBoard.hasMove(): Boolean = firstMove() != null

/** Any move that can be made. */
fun GemBoard.firstMove(): GemMove? = (0 until CELLS * 2).firstNotNullOfOrNull { code -> GemMove.of(code)?.takeIf(::allows) }

private fun GemBoard.cellsWith(color: Int): List<Int> = indices.filter { this[it].color == color }

/** Runs that cross belong together. */
private fun groups(runs: List<Run>): List<List<Run>> {
    var groups = emptyList<List<Run>>()
    for (run in runs) {
        val (crossing, others) = groups.partition { group -> group.any { it.cells.any(run.cells::contains) } }
        groups = others + listOf(crossing.flatten() + run)
    }
    return groups
}

/**
 * The special gem a match leaves behind, and where: at the gem that was moved, or else at the
 * crossing or in the middle.
 */
private fun specialFrom(group: List<Run>, board: GemBoard, moved: List<Int>): Pair<Int, Gem>? {
    val rows = group.filter { it.isRow }.flatMap { it.cells }
    val columns = group.filter { !it.isRow }.flatMap { it.cells }
    val crossings = rows.filter { it in columns }
    val length = group.maxOf { it.cells.size }
    // The first one, rows before columns, so it doesn't depend on how the group was put together.
    val longest = group.filter { it.cells.size == length }
        .minWith(compareByDescending<Run> { it.isRow }.thenBy { it.cells.first() })
    val color = board[longest.cells.first()].color
    val movedCell = moved.firstOrNull { it in rows || it in columns }
    return when {
        length >= 5 -> (movedCell ?: longest.cells[length / 2]) to Gem.COLOR_BOMB
        crossings.isNotEmpty() -> (movedCell ?: crossings.min()) to Gem(color, GemAction.BOMB)
        length == 4 -> (movedCell ?: longest.cells[2]) to
            Gem(color, if (longest.isRow) GemAction.CLEARS_ROW else GemAction.CLEARS_COLUMN)
        else -> null
    }
}

/** The color there is most of; the lowest number of those that tie. */
private fun GemBoard.mostCommonColor(): Int = (0 until GemBlitz.COLOR_COUNT).maxBy { cellsWith(it).size }

/** What a gem takes with it when it is cleared. */
private fun GemBoard.blastOf(cell: Int): List<Int> {
    val row = cell / SIZE
    val column = cell % SIZE
    return when (this[cell].action) {
        GemAction.PLAIN -> emptyList()
        GemAction.CLEARS_ROW -> indices.filter { it / SIZE == row }
        GemAction.CLEARS_COLUMN -> indices.filter { it % SIZE == column }
        GemAction.BOMB -> indices.filter { it / SIZE in row - 1..row + 1 && it % SIZE in column - 1..column + 1 }
        GemAction.COLOR_BOMB -> cellsWith(mostCommonColor())
    }
}

/** [cells], and everything that special gems among them take along. [spent] ones do nothing more. */
private fun GemBoard.withBlasts(cells: List<Int>, spent: List<Int> = emptyList()): Set<Int> {
    val cleared = cells.toMutableSet()
    val waiting = ArrayDeque(cleared.filter { it !in spent })
    while (waiting.isNotEmpty()) {
        blastOf(waiting.removeFirst()).filterTo(waiting) { cleared.add(it) && it !in spent }
    }
    return cleared
}

/** A board without matches and with a move to make. */
private fun newBoard(random: GemRandom): GemBoard {
    while (true) {
        val board = mutableListOf<Gem>()
        for (cell in 0 until CELLS) {
            val colors = (0 until GemBlitz.COLOR_COUNT).filterNot { color ->
                (cell % SIZE >= 2 && board[cell - 1].color == color && board[cell - 2].color == color) ||
                    (cell / SIZE >= 2 && board[cell - SIZE].color == color && board[cell - 2 * SIZE].color == color)
            }
            board += Gem(colors[random.next(colors.size)])
        }
        if (board.hasMove()) return board
    }
}

/** The same gems in other places, without matches and with a move to make. */
private fun reshuffled(board: GemBoard, random: GemRandom): GemBoard {
    repeat(100) {
        val result = board.toMutableList()
        for (cell in CELLS - 1 downTo 1) {
            val other = random.next(cell + 1)
            result[cell] = result[other].also { result[other] = result[cell] }
        }
        if (result.runs().isEmpty() && result.hasMove()) return result
    }
    return newBoard(random)
}
