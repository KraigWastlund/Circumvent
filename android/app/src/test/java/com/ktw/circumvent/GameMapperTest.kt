package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.GameMapper
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GemBlitzEntry
import com.ktw.circumvent.model.GemBlitzResults
import com.ktw.circumvent.model.GemMove
import com.ktw.circumvent.model.HuntGrid
import com.ktw.circumvent.model.LetterMark.ABSENT
import com.ktw.circumvent.model.LetterMark.CORRECT
import com.ktw.circumvent.model.LetterMark.PRESENT
import com.ktw.circumvent.model.LinksGuess
import com.ktw.circumvent.model.LinksMark
import com.ktw.circumvent.model.LinksState
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.Slide
import com.ktw.circumvent.model.SprintEntry
import com.ktw.circumvent.model.SprintResults
import com.ktw.circumvent.model.StartedGame
import com.ktw.circumvent.model.SudokuEntry
import com.ktw.circumvent.model.SudokuMini
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.model.TriviaEntry
import com.ktw.circumvent.model.TriviaLevel
import com.ktw.circumvent.model.TriviaResults
import com.ktw.circumvent.model.WordGuessState
import com.ktw.circumvent.model.WordHuntEntry
import com.ktw.circumvent.model.WordHuntResults
import com.ktw.circumvent.util.MessageEditing
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The examples the server's own tests and the iPhone's use too. */
internal object GameContract {
    private val file = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "firebase/tests/gameContract.json") }.first { it.exists() }
    private val all = JSONObject(file.readText())
    val wordGuess = plain(all.getJSONObject("wordGuess")) as Map<*, *>
    val refusals = plain(all.getJSONObject("refusals")) as Map<*, *> +
        plain(all.getJSONObject("wordBomb").getJSONObject("refusals")) as Map<*, *>

    /** Everything about Trivia is at the top of the file. */
    private val trivia = plain(all) as Map<*, *>

    @Suppress("UNCHECKED_CAST")
    fun trivia(vararg path: String) = path.fold(trivia as Any?) { value, key -> (value as Map<*, *>)[key] } as Map<String, Any?>

    fun gemBlitz(vararg path: String) = trivia("gemBlitz", *path)

    fun wordHunt(vararg path: String) = trivia("wordHunt", *path)

    fun links(vararg path: String) = trivia("links", *path)

    fun sprint(vararg path: String) = trivia("sprint2048", *path)

    fun sudoku(vararg path: String) = trivia("sudokuMini", *path)

    fun bomb(vararg path: String) = trivia("wordBomb", *path)

    fun quickDraw(vararg path: String) = trivia("quickDraw", *path)

    fun at(vararg path: String): Any? = path.fold(wordGuess as Any?) { value, key -> (value as Map<*, *>)[key] }

    @Suppress("UNCHECKED_CAST")
    fun map(vararg path: String) = at(*path) as Map<String, Any?>

    private fun plain(value: Any?): Any? = when (value) {
        is JSONObject -> value.keys().asSequence().associateWith { plain(value.get(it)) }
        is JSONArray -> List(value.length()) { plain(value.get(it)) }
        else -> value
    }
}

class GameMapperTest {
    @Test
    fun requestsAreWhatTheServerExpects() {
        assertEquals(GameContract.at("startGame", "request"), GameMapper.startRequest("chat1", GameKind.WordGuessGame))
        assertEquals(GameContract.at("joinGame", "request"), GameMapper.joinRequest("chat1", "game1"))
        assertEquals(GameContract.at("guessWord", "request"), GameMapper.guessRequest("chat1", "game1", "PAPER", 0))
    }

    @Test
    fun startingSaysWhetherTheChatHadItsGameToday() {
        assertEquals(StartedGame("game1"), GameMapper.started(GameContract.at("startGame", "reply")))
        assertEquals(
            StartedGame("game1", TodaysGame.STARTED),
            GameMapper.started(GameContract.at("startGame", "replyWhenStarted")),
        )
        assertEquals(
            StartedGame("game1", TodaysGame.PLAYED),
            GameMapper.started(GameContract.at("startGame", "replyWhenPlayed")),
        )
        // A word from a later version still opens the game.
        assertEquals(StartedGame("game1"), GameMapper.started(mapOf("gameId" to "game1", "already" to "new")))
        assertNull(GameMapper.started(mapOf("already" to "played")))
        // Today's card was deleted: the server's own sentence shows.
        val deleted = "Today's Word Guess was deleted. Come back tomorrow for a new one."
        assertEquals(deleted, GameException.of("FAILED_PRECONDITION", null, deleted).message)
    }

    @Test
    fun repliesWhilePlaying() {
        assertEquals(WordGuessState.Playing(emptyList()), GameMapper.state(GameContract.at("joinGame", "replyBeforeGuessing")))
        val state = GameMapper.state(GameContract.at("guessWord", "reply")) as WordGuessState.Playing
        assertEquals("PAPER", state.guesses.single().word)
        assertEquals(listOf(PRESENT, PRESENT, CORRECT, PRESENT, ABSENT), state.guesses.single().marks)
    }

    @Test
    fun repliesOnceDone() {
        val last = GameMapper.state(GameContract.at("guessWord", "lastReply")) as WordGuessState.Done
        assertEquals("APPLE", last.results.word)
        assertFalse(last.isFinished)
        val done = GameMapper.state(GameContract.at("joinGame", "replyAfterPlaying")) as WordGuessState.Done
        assertTrue(done.isFinished)
        assertEquals(setOf("ann", "ben"), done.results.patterns.keys)
        assertEquals(6, done.results.patterns.getValue("ben").size)
        assertEquals(done.results, GameMapper.results(GameContract.map("results")))
    }

    @Test
    fun brokenRepliesAreRefused() {
        assertNull(GameMapper.state(null))
        assertNull(GameMapper.state(mapOf("questions" to emptyList<Any>())))
        assertNull(GameMapper.state(mapOf("board" to mapOf("guesses" to listOf("paper"), "marks" to emptyList<String>()))))
        assertNull(GameMapper.state(mapOf("board" to mapOf("guesses" to listOf("paper"), "marks" to listOf("ppxpa")))))
        assertNull(GameMapper.state(mapOf("board" to mapOf("guesses" to listOf("paper"), "marks" to listOf("ppcpaz")))))
    }

    @Test
    fun triviaRequestsAndReplies() {
        assertEquals(GameContract.trivia("startGame", "request"), GameMapper.startRequest("chat1", GameKind.TriviaGame(TriviaLevel.EASY)))
        val picks = listOf(0, 1, 2, 3, 0, 1, 2, 3, 1, 2)
        assertEquals(GameContract.trivia("submitGame", "request"), GameMapper.submitRequest("chat1", "game1", picks))

        val questions = GameMapper.triviaEntry(GameContract.trivia("joinGame", "replyBeforePlaying")) as TriviaEntry.Questions
        assertEquals(10, questions.questions.size)
        assertEquals(4, questions.questions.first().choices.size)

        val sent = GameMapper.triviaEntry(GameContract.trivia("submitGame", "reply")) as TriviaEntry.Played
        assertEquals(8, sent.score)
        assertEquals(picks, sent.picks)
        assertFalse(sent.isFinished)
        val played = GameMapper.triviaEntry(GameContract.trivia("joinGame", "replyAfterPlaying")) as TriviaEntry.Played
        assertTrue(played.isFinished)
        assertEquals(mapOf("ann" to 8, "ben" to 6), played.results.scores)
        assertEquals(played.results, GameMapper.results(GameContract.trivia("results")))
        // Firestore gives whole numbers as Long.
        assertEquals(mapOf("ann" to 8), (GameMapper.results(mapOf("questions" to emptyList<Any>(), "scores" to mapOf("ann" to 8L))) as TriviaResults).scores)
    }

    @Test
    fun wordHuntRequestsAndReplies() {
        assertEquals(GameContract.wordHunt("startGame", "request"), GameMapper.startRequest("chat1", GameKind.WordHuntGame))
        for ((reply, today) in listOf("reply" to null, "replyWhenStarted" to TodaysGame.STARTED, "replyWhenPlayed" to TodaysGame.PLAYED)) {
            assertEquals(StartedGame("game1", today), GameMapper.started(GameContract.wordHunt("startGame", reply)))
        }
        val words = listOf("star", "quilt", "tequila", "nit")
        assertEquals(GameContract.wordHunt("submitGame", "request"), GameMapper.wordsRequest("chat1", "game1", words, 3100))
        assertEquals(
            WordHuntEntry.Start(HuntGrid("s t a r e l i n d qu o g e a r t".split(" ")), 90_000),
            GameMapper.wordHuntEntry(GameContract.wordHunt("joinGame", "replyBeforePlaying")),
        )
        assertEquals(
            WordHuntEntry.Played(3100, words, WordHuntResults(mapOf("ann" to 3100), mapOf("ann" to "tequila")), isFinished = false),
            GameMapper.wordHuntEntry(GameContract.wordHunt("submitGame", "reply")),
        )
        val played = GameMapper.wordHuntEntry(GameContract.wordHunt("joinGame", "replyAfterPlaying")) as WordHuntEntry.Played
        assertTrue(played.isFinished)
        assertEquals(played.results, GameMapper.results(GameContract.wordHunt("results")))
        assertEquals(WordHuntResults(emptyMap(), emptyMap()), GameMapper.results(GameContract.wordHunt("newResults")))
        assertNull(GameMapper.wordHuntEntry(null))
        assertNull(GameMapper.wordHuntEntry(mapOf("grid" to listOf("a", "b"), "msLeft" to 90_000)))
        assertTrue(GameMapper.game(GameContract.wordHunt("finishedGame"))!!.isFinished)
    }

    @Test
    fun sprintRequestsAndReplies() {
        assertEquals(GameContract.sprint("startGame", "request"), GameMapper.startRequest("chat1", GameKind.SprintGame))
        for ((reply, today) in listOf("reply" to null, "replyWhenStarted" to TodaysGame.STARTED, "replyWhenPlayed" to TodaysGame.PLAYED)) {
            assertEquals(StartedGame("game1", today), GameMapper.started(GameContract.sprint("startGame", reply)))
        }
        val request = GameContract.sprint("submitGame", "request")
        val moves = (request["moves"] as List<*>).map { Slide.entries[(it as Number).toInt()] }
        assertEquals(request, GameMapper.sprintRequest("chat1", "game1", moves, 240))
        assertEquals(SprintEntry.Start(20261225, 180_000), GameMapper.sprintEntry(GameContract.sprint("joinGame", "replyBeforePlaying")))
        assertEquals(
            SprintEntry.Played(240, SprintResults(mapOf("ann" to 240), mapOf("ann" to 32)), isFinished = false),
            GameMapper.sprintEntry(GameContract.sprint("submitGame", "reply")),
        )
        val played = GameMapper.sprintEntry(GameContract.sprint("joinGame", "replyAfterPlaying")) as SprintEntry.Played
        assertTrue(played.isFinished)
        assertEquals(played.results, GameMapper.results(GameContract.sprint("results")))
        assertEquals(SprintResults(emptyMap(), emptyMap()), GameMapper.results(GameContract.sprint("newResults")))
        assertNull(GameMapper.sprintEntry(null))
        assertNull(GameMapper.sprintEntry(mapOf("seed" to 1)))
        assertTrue(GameMapper.game(GameContract.sprint("finishedGame"))!!.isFinished)
    }

    @Test
    fun sudokuRequestsAndReplies() {
        assertEquals(GameContract.sudoku("startGame", "request"), GameMapper.startRequest("chat1", GameKind.SudokuGame))
        for ((reply, today) in listOf("reply" to null, "replyWhenStarted" to TodaysGame.STARTED, "replyWhenPlayed" to TodaysGame.PLAYED)) {
            assertEquals(StartedGame("game1", today), GameMapper.started(GameContract.sudoku("startGame", reply)))
        }
        val start = GameMapper.sudokuEntry(GameContract.sudoku("joinGame", "replyBeforePlaying")) as SudokuEntry.Start
        assertEquals(0, start.seconds)
        // The app finds the server's solution by itself.
        val solution = SudokuMini.solve(start.puzzle)!!
        assertEquals(GameContract.sudoku("submitGame", "request"), GameMapper.sudokuRequest("chat1", "game1", solution, 1, 1))
        val sent = GameMapper.sudokuEntry(GameContract.sudoku("submitGame", "reply")) as SudokuEntry.Played
        assertEquals(solution, sent.results.solution)
        assertEquals(mapOf("ann" to 115), sent.results.seconds)
        assertFalse(sent.isFinished)
        val played = GameMapper.sudokuEntry(GameContract.sudoku("joinGame", "replyAfterPlaying")) as SudokuEntry.Played
        assertTrue(played.isFinished)
        assertEquals(played.results, GameMapper.results(GameContract.sudoku("results")))
        assertNotNull(GameMapper.results(GameContract.sudoku("newResults")))
        assertNull(GameMapper.sudokuEntry(null))
        assertNull(GameMapper.sudokuEntry(mapOf("puzzle" to "123", "seconds" to 1)))
        assertNull(GameMapper.sudokuEntry(mapOf("puzzle" to "7".repeat(36), "seconds" to 1)))
        assertTrue(GameMapper.game(GameContract.sudoku("finishedGame"))!!.isFinished)
    }

    @Test
    fun linksRequestsAndReplies() {
        assertEquals(GameContract.links("startGame", "request"), GameMapper.startRequest("chat1", GameKind.LinksGame))
        for ((reply, today) in listOf("reply" to null, "replyWhenStarted" to TodaysGame.STARTED, "replyWhenPlayed" to TodaysGame.PLAYED)) {
            assertEquals(StartedGame("game1", today), GameMapper.started(GameContract.links("startGame", reply)))
        }
        assertEquals(GameContract.links("joinGame", "request"), GameMapper.joinRequest("chat1", "game1"))
        val tried = LinksGuess(listOf("Mars", "Twix", "Snickers", "KitKat"), LinksMark.ONE_AWAY)
        assertEquals(GameContract.links("guessLinks", "request"), GameMapper.linksRequest("chat1", "game1", tried.words, 0))

        val start = GameMapper.linksState(GameContract.links("joinGame", "replyBeforeGuessing"))
        assertEquals(LinksState.Playing(linksWords, emptyList(), emptyList(), 0), start)
        assertEquals(LinksState.Playing(linksWords, listOf(tried), emptyList(), 30), GameMapper.linksState(GameContract.links("guessLinks", "reply")))
        val going = GameMapper.linksState(GameContract.links("joinGame", "replyWhileGuessing")) as LinksState.Playing
        assertEquals(listOf(linksGroups[1]) to 75, going.found to going.seconds)

        val done = GameMapper.linksState(GameContract.links("guessLinks", "lastReply")) as LinksState.Done
        assertFalse(done.isFinished)
        assertEquals(linksGroups, done.results.groups)
        assertEquals(listOf(tried.mark) + List(4) { LinksMark.CORRECT }, done.guesses.map { it.mark })
        assertEquals(mapOf("ann" to linksPattern("0111", "1111", "0000", "2222", "3333")), done.results.patterns)
        assertEquals(mapOf("ann" to 125), done.results.seconds)
        val after = GameMapper.linksState(GameContract.links("joinGame", "replyAfterPlaying")) as LinksState.Done
        assertTrue(after.isFinished)
        assertEquals(after.results, GameMapper.results(GameContract.links("results")))
        assertEquals(done.results.copy(patterns = emptyMap(), seconds = emptyMap()), GameMapper.results(GameContract.links("newResults")))
        assertNull(GameMapper.linksState(null))
        assertNull(GameMapper.linksState(mapOf("board" to mapOf("words" to listOf("Mars")))))
        assertTrue(GameMapper.game(GameContract.links("finishedGame"))!!.isFinished)
    }

    @Test
    fun gemBlitzRequestsAndReplies() {
        assertEquals(GameContract.gemBlitz("startGame", "request"), GameMapper.startRequest("chat1", GameKind.GemBlitzGame))
        for ((reply, today) in listOf("reply" to null, "replyWhenStarted" to TodaysGame.STARTED, "replyWhenPlayed" to TodaysGame.PLAYED)) {
            assertEquals(StartedGame("game1", today), GameMapper.started(GameContract.gemBlitz("startGame", reply)))
        }
        val request = GameContract.gemBlitz("submitGame", "request")
        val moves = (request["moves"] as List<*>).map { GemMove.of(it as Int)!! }
        assertEquals(request, GameMapper.movesRequest("chat1", "game1", moves, 8360))

        assertEquals(GemBlitzEntry.Start(20261225), GameMapper.gemBlitzEntry(GameContract.gemBlitz("joinGame", "replyBeforePlaying")))
        assertEquals(GemBlitzEntry.Start(4294967295), GameMapper.gemBlitzEntry(mapOf("seed" to 4294967295.0)))
        val sent = GameMapper.gemBlitzEntry(GameContract.gemBlitz("submitGame", "reply")) as GemBlitzEntry.Played
        assertEquals(GemBlitzEntry.Played(8360, GemBlitzResults(mapOf("ann" to 8360)), isFinished = false), sent)
        val played = GameMapper.gemBlitzEntry(GameContract.gemBlitz("joinGame", "replyAfterPlaying")) as GemBlitzEntry.Played
        assertTrue(played.isFinished)
        assertEquals(played.results, GameMapper.results(GameContract.gemBlitz("results")))
        assertEquals(GemBlitzResults(emptyMap()), GameMapper.results(GameContract.gemBlitz("newResults")))
        assertNull(GameMapper.gemBlitzEntry(null))
        assertNull(GameMapper.gemBlitzEntry(mapOf("result" to mapOf("score" to 1))))
        assertNull(GameMapper.results(mapOf("seed" to 1)))
    }

    @Test
    fun brokenTriviaIsRefused() {
        fun results(answer: Any?) = GameMapper.results(
            mapOf("questions" to listOf(mapOf("text" to "?", "choices" to listOf("A", "B"), "answer" to answer)), "scores" to emptyMap<String, Int>()),
        )
        assertTrue(results(1) is TriviaResults)
        assertNull(results(2))
        assertNull(results(null))
        assertNull(GameMapper.triviaEntry(null))
        assertNull(GameMapper.triviaEntry(mapOf("questions" to emptyList<Any>())))
        assertNull(GameMapper.triviaEntry(GameContract.map("joinGame", "replyBeforeGuessing")))
    }

    @Test
    fun gameDocuments() {
        assertEquals(ChatGame(false, listOf("ann", "ben"), listOf("ann")), GameMapper.game(GameContract.map("openGame")))
        assertTrue(GameMapper.game(GameContract.map("finishedGame"))!!.isFinished)
        assertEquals(ChatGame(false, listOf("ann", "ben"), listOf("ann")), GameMapper.game(GameContract.trivia("openGame")))
        assertEquals(ChatGame(false, listOf("ann", "ben"), listOf("ann")), GameMapper.game(GameContract.gemBlitz("openGame")))
        assertTrue(GameMapper.game(GameContract.gemBlitz("finishedGame"))!!.isFinished)
        assertNull(GameMapper.game(GameContract.map("openGame") + ("kind" to "chess")))
    }

    @Test
    fun cardsAreNotTextToCopyOrEdit() {
        fun message(card: Map<*, *>) = FirestoreMapper.message(
            "game1", "chat1", card.entries.associate { it.key as String to it.value } + ("createdAt" to 1L),
        )!!
        val card = message(GameContract.map("card"))
        assertEquals(GameKind.WordGuessGame, card.game)
        assertEquals(GameContract.at("chatPreview"), MessageHelpers.previewText(card))
        val trivia = message(GameContract.trivia("card"))
        assertEquals(GameKind.TriviaGame(TriviaLevel.EASY), trivia.game)
        assertEquals("Trivia", MessageHelpers.previewText(trivia))
        val gems = message(GameContract.gemBlitz("card"))
        assertEquals(GameKind.GemBlitzGame, gems.game)
        assertEquals(GameContract.trivia("gemBlitz")["chatPreview"], MessageHelpers.previewText(gems))
        val hunt = message(GameContract.wordHunt("card"))
        assertEquals(GameKind.WordHuntGame, hunt.game)
        assertEquals(GameContract.trivia("wordHunt")["chatPreview"], MessageHelpers.previewText(hunt))
        val links = message(GameContract.links("card"))
        assertEquals(GameKind.LinksGame, links.game)
        assertEquals(GameContract.trivia("links")["chatPreview"], MessageHelpers.previewText(links))
        val sprint = message(GameContract.sprint("card"))
        assertEquals(GameKind.SprintGame, sprint.game)
        assertEquals(GameContract.trivia("sprint2048")["chatPreview"], MessageHelpers.previewText(sprint))
        val sudoku = message(GameContract.sudoku("card"))
        assertEquals(GameKind.SudokuGame, sudoku.game)
        assertEquals(GameContract.trivia("sudokuMini")["chatPreview"], MessageHelpers.previewText(sudoku))
        val draw = message(GameContract.quickDraw("card"))
        assertEquals(GameKind.QuickDrawGame, draw.game)
        assertEquals(GameContract.trivia("quickDraw")["chatPreview"], MessageHelpers.previewText(draw))
        // A level from a later version: the card shows its text.
        val unknown = message(GameContract.trivia("card") + ("game" to mapOf("id" to "game1", "kind" to "trivia", "level" to "expert")))
        assertNull(unknown.game)
        assertEquals("Ann started Trivia. Update Yak Yak to play.", MessageHelpers.previewText(unknown))
        for (message in listOf(card, trivia, gems, unknown)) {
            assertNull(MessageHelpers.copyableText(message))
            assertFalse(MessageEditing.canEdit(message, "ann"))
        }
        assertNull(message(GameContract.map("card") + ("deleted" to true)).game)
    }

    @Test
    fun everyRefusalIsKnown() {
        assertEquals(GameContract.refusals.keys, Reason.entries.map { it.wire }.toSet())
        for (reason in Reason.entries) {
            assertEquals(reason, GameException.of("FAILED_PRECONDITION", mapOf("reason" to reason.wire), "x").reason)
            // The app's own words for this one say what to do on its screen.
            if (reason != Reason.NOT_JOINED) assertEquals(GameContract.refusals[reason.wire], reason.text)
        }
        assertEquals(Reason.NOT_READY, GameException.of("NOT_FOUND", null, "x").reason)
        assertEquals("Offline", GameException.of("UNAVAILABLE", null, "Offline").message)
    }
}
