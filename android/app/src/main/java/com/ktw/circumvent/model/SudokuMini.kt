package com.ktw.circumvent.model

/**
 * The rules of Sudoku Mini that the app needs: everyone in a chat gets the same Sudoku with 6 rows,
 * 6 columns and boxes of 2 rows by 3 columns, and the fastest wins. The server makes the puzzle,
 * measures the time and checks the full board; see `firebase/functions/src/sudokuMini.ts`.
 */
object SudokuMini {
    /** `kind` of such a game. */
    const val KIND = "sudokuMini"
    const val NAME = "Mini Sudoku"
    const val SIZE = 6
    const val BOX_ROWS = 2
    const val BOX_COLUMNS = 3
    const val CELLS = SIZE * SIZE

    /** Each wrong digit and each hint adds this to someone's time. The same as in `sudokuMini.ts`. */
    const val PENALTY_SECONDS = 10

    private fun box(cell: Int) = cell / SIZE / BOX_ROWS * BOX_ROWS + cell % SIZE / BOX_COLUMNS

    /** The other cells of each cell's row, column and box, which can't have the same digit. */
    private val peers: List<Set<Int>> = List(CELLS) { cell ->
        (0 until CELLS).filterTo(mutableSetOf()) {
            it != cell && (it / SIZE == cell / SIZE || it % SIZE == cell % SIZE || box(it) == box(cell))
        }
    }

    fun peers(cell: Int): Set<Int> = peers[cell]

    /** From "4265…", 0 for an empty cell. Null for anything else. */
    fun digits(board: String?): List<Int>? =
        board?.map { if (it in '0'..'6') it - '0' else return null }?.takeIf { it.size == CELLS }

    /** The full board. A real puzzle has only one; null when there is none. */
    fun solve(puzzle: List<Int>): List<Int>? {
        val cells = puzzle.toMutableList()
        fun fill(): Boolean {
            val cell = cells.indexOf(0)
            if (cell < 0) return true
            for (digit in 1..SIZE) {
                if (peers[cell].any { cells[it] == digit }) continue
                cells[cell] = digit
                if (fill()) return true
            }
            cells[cell] = 0
            return false
        }
        return cells.takeIf { fill() }
    }

    /** The fastest, in the order they finished. The same as `sudokuWinnersOf` in `sudokuMini.ts`. */
    fun winners(playedIds: List<String>, seconds: Map<String, Int>): List<String> {
        val best = playedIds.mapNotNull { seconds[it] }.minOrNull() ?: return emptyList()
        return playedIds.filter { seconds[it] == best }
    }
}

/** Times, wrong digits and hints of everyone who has played. The times include the penalties. */
data class SudokuResults(
    val solution: List<Int>,
    /** The digits that were there from the start; 0 elsewhere. */
    val puzzle: List<Int>,
    val seconds: Map<String, Int>,
    val mistakes: Map<String, Int>,
    val hints: Map<String, Int>,
) : GameResults

/** The reply to Play: the puzzle, or the result of someone who has played. */
sealed interface SudokuEntry {
    /** @param seconds How long ago this person started. It runs on while the app is closed. */
    data class Start(val puzzle: List<Int>, val seconds: Int) : SudokuEntry

    data class Played(val results: SudokuResults, val isFinished: Boolean) : SudokuEntry
}

/**
 * One person's board. Each change gives a new one.
 *
 * Right digits and hints stay: only Undo takes a right digit away again, and nothing a hint. So
 * nobody loses time by tapping the wrong cell.
 */
data class SudokuGame(
    val puzzle: List<Int>,
    private val solution: List<Int>,
    val digits: List<Int> = puzzle,
    /** Of each cell. Those of a cell with a digit don't show. */
    val notes: List<Set<Int>> = List(SudokuMini.CELLS) { emptySet() },
    val mistakes: Int = 0,
    /** The cells a hint filled. */
    val hinted: Set<Int> = emptySet(),
    private val earlier: List<Step> = emptyList(),
) {
    /** What Undo goes back to. */
    data class Step(val digits: List<Int>, val notes: List<Set<Int>>)

    val penalty: Int get() = (mistakes + hinted.size) * SudokuMini.PENALTY_SECONDS
    val isSolved: Boolean get() = digits == solution
    val canUndo: Boolean get() = earlier.isNotEmpty()

    fun isWrong(cell: Int): Boolean = digits[cell] != 0 && digits[cell] != solution[cell]

    /** Whether something can still go in this cell. */
    fun isOpen(cell: Int): Boolean = digits[cell] != solution[cell]

    /** Whether there is something to erase. */
    fun canErase(cell: Int): Boolean = isOpen(cell) && (digits[cell] != 0 || notes[cell].isNotEmpty())

    /** Every cell with this digit is right. */
    fun isComplete(digit: Int): Boolean = solution.indices.all { solution[it] != digit || digits[it] == digit }

    /** The same digit again takes a wrong one away. */
    fun entering(cell: Int, digit: Int): SudokuGame = when {
        !isOpen(cell) -> this
        digits[cell] == digit -> erasing(cell)
        else -> with(cell, digit).copy(mistakes = if (digit == solution[cell]) mistakes else mistakes + 1)
    }

    /** Adds or removes a note. */
    fun noting(cell: Int, digit: Int): SudokuGame {
        if (!isOpen(cell)) return this
        val old = notes[cell]
        return changed(digits.with(cell, 0), notes.with(cell, if (digit in old) old - digit else old + digit))
    }

    fun erasing(cell: Int): SudokuGame =
        if (canErase(cell)) changed(digits.with(cell, 0), if (digits[cell] != 0) notes else notes.with(cell, emptySet())) else this

    fun hinting(cell: Int): SudokuGame =
        if (isOpen(cell)) with(cell, solution[cell]).copy(hinted = hinted + cell) else this

    /** Doesn't take back the time a mistake or a hint cost. */
    fun undoing(): SudokuGame {
        val (oldDigits, oldNotes) = earlier.lastOrNull() ?: return this
        val kept = oldDigits.mapIndexed { cell, digit -> if (cell in hinted) solution[cell] else digit }
        return copy(digits = kept, notes = oldNotes, earlier = earlier.dropLast(1))
    }

    /** A right digit also leaves the notes of its row, column and box. */
    private fun with(cell: Int, digit: Int): SudokuGame {
        val peers = if (digit == solution[cell]) SudokuMini.peers(cell) else emptySet()
        return changed(digits.with(cell, digit), notes.mapIndexed { other, old -> if (other in peers) old - digit else old })
    }

    private fun changed(digits: List<Int>, notes: List<Set<Int>>) =
        copy(digits = digits, notes = notes, earlier = earlier + Step(this.digits, this.notes))

    private fun <T> List<T>.with(place: Int, value: T): List<T> = toMutableList().also { it[place] = value }

    companion object {
        /** Null when the puzzle has no solution, so it isn't one. */
        fun of(puzzle: List<Int>): SudokuGame? = SudokuMini.solve(puzzle)?.let { SudokuGame(puzzle, it) }
    }
}
