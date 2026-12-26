package com.ktw.circumvent

import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GuessPattern
import com.ktw.circumvent.model.JudgedGuess
import com.ktw.circumvent.model.LetterMark
import com.ktw.circumvent.model.WordGuess
import com.ktw.circumvent.model.WordGuessResults
import com.ktw.circumvent.model.WordGuessState
import com.ktw.circumvent.ui.GameCardState
import com.ktw.circumvent.ui.WordGuessContent
import com.ktw.circumvent.ui.WordGuessSession
import com.ktw.circumvent.ui.WordGuessTexts
import com.ktw.circumvent.ui.colors
import com.ktw.circumvent.ui.toRgb
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

internal fun pattern(vararg rows: String): GuessPattern = rows.map { LetterMark.row(it)!! }
internal fun guess(word: String, marks: String) = JudgedGuess(word, LetterMark.row(marks)!!)

class WordGuessTest {
    private val solvedIn3 = pattern("aaaaa", "ppaaa", "ccccc")
    private val solvedIn2 = pattern("aaaaa", "ccccc")
    private val missed = pattern(*Array(6) { "aapac" })
    private val names = mapOf("ann" to "Ann", "ben" to "Ben", "cat" to "Cat")

    private fun resultText(vararg patterns: Pair<String, GuessPattern>) =
        WordGuessTexts.result(WordGuessTexts.scores(patterns.map { it.first }, patterns.toMap(), names::get))

    @Test
    fun keysKeepTheirBestMark() {
        val keys = WordGuess.keyMarks(listOf(guess("EERIE", "aapac"), guess("CRANE", "ccccc"), guess("EERIE", "aapac")))
        assertEquals(LetterMark.CORRECT, keys['E'])
        assertEquals(LetterMark.CORRECT, keys['R'])
        assertEquals(LetterMark.ABSENT, keys['I'])
        assertNull(keys['Z'])
    }

    @Test
    fun allLettersHaveOneKey() =
        assertEquals(('A'..'Z').toList(), WordGuess.KEY_ROWS.flatMap { it.toList() }.sorted())

    @Test
    fun lettersAreReadableOnEveryColor() {
        for (mark in LetterMark.entries) {
            assertTrue("$mark", mark.colors.fill.toRgb().contrastWith(mark.colors.letter.toRgb()) >= 4.5)
        }
    }

    @Test
    fun pointsAndSharing() {
        assertEquals("3/6", WordGuess.points(solvedIn3))
        assertEquals("X/6", WordGuess.points(missed))
        assertEquals("Word Guess 2/6\n\n⬛⬛⬛⬛⬛\n🟩🟩🟩🟩🟩", WordGuess.shareText(solvedIn2))
    }

    @Test
    fun resultsSayTheSameAsTheNotification() {
        val texts = GameContract.map("resultTexts")
        assertEquals(texts["oneGuess"], resultText("ann" to pattern("ccccc")))
        assertEquals(texts["one"], resultText("ben" to missed, "ann" to solvedIn3))
        assertEquals(texts["two"], resultText("ann" to solvedIn3, "ben" to solvedIn3))
        assertEquals(texts["three"], resultText("ann" to solvedIn3, "ben" to solvedIn3, "cat" to solvedIn3))
        assertEquals(texts["nobody"], resultText("ann" to missed))
    }

    @Test
    fun solvedComesFirstThenFewestGuesses() {
        val patterns = mapOf("ann" to missed, "ben" to solvedIn3, "cat" to solvedIn2, "dan" to solvedIn2)
        val scores = WordGuessTexts.scores(patterns.keys.toList(), patterns, names::get)
        assertEquals(listOf("Cat", "Someone", "Ben", "Ann"), scores.map { it.name })
        assertEquals(listOf(true, true, false, false), scores.map { it.isWinner })
    }

    @Test
    fun cardInEveryState() {
        fun card(game: ChatGame?, patterns: Map<String, GuessPattern>? = null) =
            GameCardState.of(GameKind.WordGuessGame, FollowedGame(game, patterns?.let { WordGuessResults("APPLE", it) }), "ann", names::get)
        assertEquals(GameCardState("Loading…"), card(null))
        assertEquals(GameCardState("Nobody has played yet", action = "Play"), card(ChatGame()))
        assertEquals(
            GameCardState("1 person has played", action = "Continue"),
            card(ChatGame(playerIds = listOf("ben", "ann"), playedIds = listOf("ben"))),
        )
        val waiting = ChatGame(playerIds = listOf("ann"), playedIds = listOf("ann"))
        // No scores before the end, also when they are known.
        assertEquals(
            GameCardState("1 person has played. Waiting for the others.", action = "See Results"),
            card(waiting, mapOf("ann" to solvedIn2)),
        )
        assertEquals(
            GameCardState("Nobody has played yet. This game is full."),
            card(ChatGame(playerIds = List(16) { "p$it" })),
        )
        assertEquals("Nobody played this game", card(ChatGame(isFinished = true)).status)
        val ended = card(ChatGame(true, listOf("ann", "ben"), listOf("ann", "ben")), mapOf("ann" to missed, "ben" to solvedIn3))
        assertEquals("Ben won Word Guess in 3 guesses", ended.status)
        assertEquals(listOf("Ben" to "3/6", "Ann" to "X/6"), ended.scores.map { it.name to it.points })
    }

    @Test
    fun wordShowsOnlyOnceDone() {
        val open = ChatGame(playerIds = listOf("ann", "ben"), playedIds = listOf("ben"))
        fun content(session: WordGuessSession, followed: FollowedGame) = WordGuessContent.of(session, followed, "ann", names::get)

        assertEquals(WordGuessContent.Loading, content(WordGuessSession(), FollowedGame()))
        assertTrue(content(WordGuessSession(), FollowedGame(open)) is WordGuessContent.Ready)
        assertEquals(WordGuessContent.Loading, content(WordGuessSession().joining(), FollowedGame(open)))
        assertTrue(content(WordGuessSession().joined(WordGuessState.Playing(emptyList())), FollowedGame(open)) is WordGuessContent.Board)

        val results = WordGuessResults("APPLE", mapOf("ann" to solvedIn2, "ben" to solvedIn3))
        val done = WordGuessState.Done(listOf(guess("PAPER", "aaaaa"), guess("APPLE", "ccccc")), results, isFinished = false)
        val shown = content(WordGuessSession().joined(done), FollowedGame(open)) as WordGuessContent.Results
        assertEquals("You found the word: 2/6", shown.own)
        assertEquals("2 people have played. The winner shows here when the game ends.", shown.status)
        assertTrue(shown.scores.none { it.isWinner })

        val ended = content(WordGuessSession(), FollowedGame(open.copy(isFinished = true), results)) as WordGuessContent.Results
        assertNull(ended.own)
        assertEquals("Ann won Word Guess in 2 guesses", ended.status)
    }
}
