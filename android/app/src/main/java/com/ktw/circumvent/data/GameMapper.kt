package com.ktw.circumvent.data

import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GuessPattern
import com.ktw.circumvent.model.JudgedGuess
import com.ktw.circumvent.model.LetterMark
import com.ktw.circumvent.model.WordGuess
import com.ktw.circumvent.model.WordGuessResults
import com.ktw.circumvent.model.WordGuessState
import java.util.Locale

/**
 * What the game functions and documents look like. `firebase/tests/gameContract.json` has
 * examples, which GameMapperTest reads. Anything that isn't as expected becomes null.
 */
object GameMapper {
    fun startRequest(chatId: String, kind: GameKind): Map<String, Any> = mapOf("chatId" to chatId, "kind" to kind.wire)

    fun joinRequest(chatId: String, gameId: String): Map<String, Any> = mapOf("chatId" to chatId, "gameId" to gameId)

    fun guessRequest(chatId: String, gameId: String, word: String, turn: Int): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("guess" to word.lowercase(Locale.ROOT), "turn" to turn)

    fun startedId(reply: Any?): String? = ((reply as? Map<*, *>)?.get("gameId") as? String)?.takeIf { it.isNotEmpty() }

    /** From the reply to joining or guessing. */
    fun state(reply: Any?): WordGuessState? {
        val fields = reply as? Map<*, *> ?: return null
        val result = fields["result"] as? Map<*, *>
            ?: return guesses(fields["board"] as? Map<*, *>)?.let { WordGuessState.Playing(it) }
        return WordGuessState.Done(
            guesses = guesses(result) ?: return null,
            results = results(result) ?: return null,
            isFinished = result["finished"] == true,
        )
    }

    private fun guesses(board: Map<*, *>?): List<JudgedGuess>? {
        val words = board?.get("guesses") as? List<*> ?: return null
        val marks = pattern(board["marks"]) ?: return null
        if (words.size != marks.size) return null
        return words.zip(marks) { word, row -> JudgedGuess(capitals(word) ?: return null, row) }
    }

    fun results(data: Map<*, *>): WordGuessResults? {
        val patterns = data["patterns"] as? Map<*, *> ?: return null
        return WordGuessResults(
            word = capitals(data["word"]) ?: return null,
            patterns = patterns.entries.associate { (uid, value) ->
                (uid as? String ?: return null) to (pattern(value) ?: return null)
            },
        )
    }

    private fun pattern(value: Any?): GuessPattern? =
        (value as? List<*>)?.map { LetterMark.row(it) ?: return null }

    private fun capitals(value: Any?): String? =
        (value as? String)?.takeIf { it.length == WordGuess.WORD_LENGTH }?.uppercase(Locale.ROOT)

    fun game(data: Map<String, *>): ChatGame? {
        if (GameKind.fromWire(data["kind"]) == null) return null
        val status = (data["status"] as? String)?.takeIf { it == "open" || it == "finished" } ?: return null
        return ChatGame(
            isFinished = status == "finished",
            playerIds = (data["playerIds"] as? List<*> ?: return null).filterIsInstance<String>(),
            playedIds = (data["playedIds"] as? List<*> ?: return null).filterIsInstance<String>(),
        )
    }

    /** From the `game` map of a message. */
    fun cardKind(value: Any?): GameKind? = GameKind.fromWire((value as? Map<*, *>)?.get("kind"))
}
