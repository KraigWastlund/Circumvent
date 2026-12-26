package com.ktw.circumvent.data

import com.google.firebase.FirebaseApp
import com.ktw.circumvent.model.SudokuGame
import com.ktw.circumvent.model.SudokuMini

/**
 * The boards of games of Sudoku Mini that aren't sent yet, with their notes, mistakes and hints. The
 * server only gets a full one, so they stay on this phone until then. Used on the main thread.
 */
class SudokuBoards(private val storage: DraftStorage) {
    /** Drops the games of whoever signed out. */
    fun keepOnly(uid: String?) =
        storage.keys().filter { uid == null || !it.startsWith("$uid/") }.forEach { storage.set(it, null) }

    /** The board as it was left, or [fresh] when there is none for this puzzle. */
    fun load(uid: String, gameId: String, fresh: SudokuGame): SudokuGame {
        val (board, noted, mistakes, hints) = storage.get("$uid/$gameId")?.split(";")?.takeIf { it.size == 4 } ?: return fresh
        val digits = SudokuMini.digits(board) ?: return fresh
        val notes = noted.split(",").map { cell -> cell.map { it.digitToIntOrNull() ?: return fresh }.toSet() }
        val isSamePuzzle = fresh.puzzle.indices.all { fresh.puzzle[it] == 0 || fresh.puzzle[it] == digits[it] }
        if (!isSamePuzzle || notes.size != SudokuMini.CELLS) return fresh
        return fresh.copy(
            digits = digits,
            notes = notes,
            mistakes = mistakes.toIntOrNull() ?: return fresh,
            hinted = hints.split(",").mapNotNull { it.toIntOrNull() }.toSet(),
        )
    }

    fun save(uid: String, gameId: String, game: SudokuGame) = storage.set(
        "$uid/$gameId",
        listOf(
            game.digits.joinToString(""),
            game.notes.joinToString(",") { it.sorted().joinToString("") },
            game.mistakes.toString(),
            game.hinted.joinToString(","),
        ).joinToString(";"),
    )

    fun remove(uid: String, gameId: String) = storage.set("$uid/$gameId", null)

    companion object {
        val shared by lazy { SudokuBoards(PreferencesDraftStorage(FirebaseApp.getInstance().applicationContext, "sudokuBoards")) }
    }
}
