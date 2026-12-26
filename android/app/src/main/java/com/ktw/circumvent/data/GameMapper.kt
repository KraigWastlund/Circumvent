package com.ktw.circumvent.data

import com.ktw.circumvent.model.AnsweredTriviaQuestion
import com.ktw.circumvent.model.BombAction
import com.ktw.circumvent.model.BombEvent
import com.ktw.circumvent.model.BombProblem
import com.ktw.circumvent.model.BombReply
import com.ktw.circumvent.model.BombState
import com.ktw.circumvent.model.BombTurn
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.DrawColor
import com.ktw.circumvent.model.DrawLive
import com.ktw.circumvent.model.DrawLobby
import com.ktw.circumvent.model.DrawReply
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.GemBlitzEntry
import com.ktw.circumvent.model.GemBlitzResults
import com.ktw.circumvent.model.GemMove
import com.ktw.circumvent.model.GuessDraft
import com.ktw.circumvent.model.GuessPattern
import com.ktw.circumvent.model.HuntGrid
import com.ktw.circumvent.model.JudgedGuess
import com.ktw.circumvent.model.LetterMark
import com.ktw.circumvent.model.Links
import com.ktw.circumvent.model.LinksGroup
import com.ktw.circumvent.model.LinksGuess
import com.ktw.circumvent.model.LinksLevel
import com.ktw.circumvent.model.LinksMark
import com.ktw.circumvent.model.LinksResults
import com.ktw.circumvent.model.LinksState
import com.ktw.circumvent.model.QuickDraw
import com.ktw.circumvent.model.QuickDrawResults
import com.ktw.circumvent.model.Slide
import com.ktw.circumvent.model.Sprint2048
import com.ktw.circumvent.model.SprintEntry
import com.ktw.circumvent.model.SprintResults
import com.ktw.circumvent.model.StartedGame
import com.ktw.circumvent.model.StrokePart
import com.ktw.circumvent.model.SudokuEntry
import com.ktw.circumvent.model.SudokuMini
import com.ktw.circumvent.model.SudokuResults
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.model.Trivia
import com.ktw.circumvent.model.TriviaEntry
import com.ktw.circumvent.model.TriviaLevel
import com.ktw.circumvent.model.TriviaQuestion
import com.ktw.circumvent.model.TriviaResults
import com.ktw.circumvent.model.WordBomb
import com.ktw.circumvent.model.WordGuess
import com.ktw.circumvent.model.WordGuessResults
import com.ktw.circumvent.model.WordGuessState
import com.ktw.circumvent.model.WordHunt
import com.ktw.circumvent.model.WordHuntEntry
import com.ktw.circumvent.model.WordHuntResults
import com.ktw.circumvent.model.WrongGuess
import com.google.firebase.Timestamp
import java.util.Locale

/**
 * What the game functions and documents look like. `firebase/tests/gameContract.json` has
 * examples, which GameMapperTest reads. Anything that isn't as expected becomes null.
 */
object GameMapper {
    fun startRequest(chatId: String, kind: GameKind): Map<String, Any> = buildMap {
        put("chatId", chatId)
        put("kind", kind.wire)
        if (kind is GameKind.TriviaGame) put("level", kind.level.wire)
    }

    fun playAgainRequest(chatId: String, kind: GameKind, gameId: String): Map<String, Any> =
        startRequest(chatId, kind) + mapOf("rematchOf" to gameId)

    fun joinRequest(chatId: String, gameId: String): Map<String, Any> = mapOf("chatId" to chatId, "gameId" to gameId)

    fun guessRequest(chatId: String, gameId: String, word: String, turn: Int): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("guess" to word.lowercase(Locale.ROOT), "turn" to turn)

    fun submitRequest(chatId: String, gameId: String, answers: List<Int>): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("answers" to answers)

    fun movesRequest(chatId: String, gameId: String, moves: List<GemMove>, score: Int): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("moves" to moves.map { it.code }, "score" to score)

    fun wordsRequest(chatId: String, gameId: String, words: List<String>, score: Int): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("words" to words, "score" to score)

    fun linksRequest(chatId: String, gameId: String, words: List<String>, turn: Int): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("words" to words, "turn" to turn)

    fun sprintRequest(chatId: String, gameId: String, moves: List<Slide>, score: Int): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("moves" to moves.map { it.ordinal }, "score" to score)

    fun sudokuRequest(chatId: String, gameId: String, board: List<Int>, mistakes: Int, hints: Int): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("board" to board.joinToString(""), "mistakes" to mistakes, "hints" to hints)

    fun bombRequest(chatId: String, gameId: String, action: BombAction): Map<String, Any> =
        joinRequest(chatId, gameId) + ("action" to action.wire) + when (action) {
            is BombAction.Word -> mapOf("turn" to action.turn, "word" to action.word)
            is BombAction.Boom -> mapOf("turn" to action.turn)
            BombAction.Join -> HAS_LOBBY
            BombAction.Leave, BombAction.Start -> emptyMap()
        }

    /** A problem this version doesn't know is one with the word. */
    fun bombReply(reply: Any?): BombReply? {
        val fields = reply as? Map<*, *> ?: return null
        return BombReply(
            now = long(fields["now"]) ?: return null,
            problem = fields["problem"]?.let { wire -> BombProblem.entries.firstOrNull { it.wire == wire } ?: BombProblem.NOT_A_WORD },
        )
    }

    /** This app has the button for the host of a live game. */
    private val HAS_LOBBY = mapOf("lobby" to true)

    /** Joining Quick Draw, starting it, leaving it before it began, or going on once the time is up. */
    fun quickDrawRequest(chatId: String, gameId: String, action: String): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("action" to action) + if (action == "leave") emptyMap() else HAS_LOBBY

    fun drawGuessRequest(chatId: String, gameId: String, round: Int, guess: String): Map<String, Any> =
        joinRequest(chatId, gameId) + mapOf("action" to "guess", "round" to round, "guess" to guess)

    fun started(reply: Any?): StartedGame? {
        val fields = reply as? Map<*, *>
        val gameId = (fields?.get("gameId") as? String)?.takeIf { it.isNotEmpty() } ?: return null
        // A word this version doesn't know still opens the game.
        return StartedGame(gameId, TodaysGame.entries.firstOrNull { it.wire == fields["already"] })
    }

    /** From the reply to joining a game of Word Guess, or guessing. */
    fun state(reply: Any?): WordGuessState? {
        val fields = reply as? Map<*, *> ?: return null
        val result = fields["result"] as? Map<*, *>
            ?: return guesses(fields["board"] as? Map<*, *>)?.let { WordGuessState.Playing(it) }
        return WordGuessState.Done(
            guesses = guesses(result) ?: return null,
            results = wordGuessResults(result) ?: return null,
            isFinished = result["finished"] == true,
        )
    }

    private fun guesses(board: Map<*, *>?): List<JudgedGuess>? {
        val words = board?.get("guesses") as? List<*> ?: return null
        val marks = pattern(board["marks"]) ?: return null
        if (words.size != marks.size) return null
        return words.zip(marks) { word, row -> JudgedGuess(capitals(word) ?: return null, row) }
    }

    /** From the reply to joining a game of Trivia, or sending answers. */
    fun triviaEntry(reply: Any?): TriviaEntry? {
        val fields = reply as? Map<*, *> ?: return null
        val result = fields["result"] as? Map<*, *> ?: return questions(fields["questions"])?.let { TriviaEntry.Questions(it) }
        return TriviaEntry.Played(
            score = int(result["score"]) ?: return null,
            picks = (result["picks"] as? List<*>)?.map { int(it) ?: return null } ?: return null,
            results = triviaResults(result) ?: return null,
            isFinished = result["finished"] == true,
        )
    }

    private fun questions(value: Any?): List<TriviaQuestion>? = (value as? List<*>)
        ?.map { question(it as? Map<*, *>) ?: return null }
        ?.takeIf { it.isNotEmpty() }

    private fun question(data: Map<*, *>?): TriviaQuestion? {
        val choices = (data?.get("choices") as? List<*>)?.map { it as? String ?: return null } ?: return null
        return TriviaQuestion(data["text"] as? String ?: return null, choices)
    }

    /** From the reply to joining a game of Gem Blitz, or sending the moves. */
    fun gemBlitzEntry(reply: Any?): GemBlitzEntry? {
        val fields = reply as? Map<*, *> ?: return null
        val result = fields["result"] as? Map<*, *>
            ?: return (fields["seed"] as? Number)?.let { GemBlitzEntry.Start(it.toLong()) }
        return GemBlitzEntry.Played(
            score = int(result["score"]) ?: return null,
            results = gemBlitzResults(result) ?: return null,
            isFinished = result["finished"] == true,
        )
    }

    /** From the reply to joining a game of Word Hunt, or sending the words. */
    fun wordHuntEntry(reply: Any?): WordHuntEntry? {
        val fields = reply as? Map<*, *> ?: return null
        val result = fields["result"] as? Map<*, *> ?: return WordHuntEntry.Start(
            grid = strings(fields["grid"])?.takeIf { it.size == WordHunt.GRID_SIZE * WordHunt.GRID_SIZE }?.let(::HuntGrid)
                ?: return null,
            msLeft = (fields["msLeft"] as? Number)?.toLong() ?: return null,
        )
        return WordHuntEntry.Played(
            score = int(result["score"]) ?: return null,
            words = strings(result["words"]) ?: return null,
            results = wordHuntResults(result) ?: return null,
            isFinished = result["finished"] == true,
        )
    }

    private fun strings(value: Any?): List<String>? = (value as? List<*>)?.map { it as? String ?: return null }

    private fun wordHuntResults(data: Map<*, *>): WordHuntResults? = WordHuntResults(
        scores = scores(data) ?: return null,
        bestWords = (data["bestWords"] as? Map<*, *> ?: return null).entries.associate { (uid, word) ->
            (uid as? String ?: return null) to (word as? String ?: return null)
        },
    )

    /** From the reply to joining a game of Links, or trying four words. */
    fun linksState(reply: Any?): LinksState? {
        val fields = reply as? Map<*, *> ?: return null
        val result = fields["result"] as? Map<*, *> ?: return linksBoard(fields["board"] as? Map<*, *> ?: return null)
        return LinksState.Done(
            guesses = linksGuesses(result["guesses"]) ?: return null,
            results = linksResults(result) ?: return null,
            isFinished = result["finished"] == true,
        )
    }

    private fun linksBoard(board: Map<*, *>): LinksState.Playing? = LinksState.Playing(
        words = strings(board["words"])?.takeIf { it.size == Links.GROUP_SIZE * Links.GROUP_COUNT } ?: return null,
        guesses = linksGuesses(board["guesses"]) ?: return null,
        found = (board["found"] as? List<*>)?.map { group ->
            linksGroup(group, int((group as? Map<*, *>)?.get("level"))) ?: return null
        } ?: return null,
        seconds = int(board["seconds"]) ?: return null,
    )

    private fun linksGuesses(value: Any?): List<LinksGuess>? = (value as? List<*>)?.map { guess ->
        val fields = guess as? Map<*, *> ?: return null
        LinksGuess(
            words = strings(fields["words"]) ?: return null,
            mark = LinksMark.entries.firstOrNull { it.wire == fields["mark"] } ?: return null,
        )
    }

    private fun linksGroup(value: Any?, level: Int?): LinksGroup? {
        val fields = value as? Map<*, *> ?: return null
        return LinksGroup(
            level = LinksLevel.entries.getOrNull(level ?: return null) ?: return null,
            name = fields["name"] as? String ?: return null,
            words = strings(fields["words"]) ?: return null,
        )
    }

    private fun linksResults(data: Map<*, *>): LinksResults? = LinksResults(
        groups = (data["groups"] as? List<*>)?.mapIndexed { level, group -> linksGroup(group, level) ?: return null } ?: return null,
        patterns = (data["patterns"] as? Map<*, *> ?: return null).entries.associate { (uid, rows) ->
            (uid as? String ?: return null) to ((rows as? List<*>)?.map { LinksLevel.row(it) ?: return null } ?: return null)
        },
        seconds = numbers(data["seconds"]) ?: return null,
    )

    /** From the reply to joining a game of 2048 Sprint, or sending the moves. */
    fun sprintEntry(reply: Any?): SprintEntry? {
        val fields = reply as? Map<*, *> ?: return null
        val result = fields["result"] as? Map<*, *> ?: return SprintEntry.Start(
            seed = (fields["seed"] as? Number)?.toLong() ?: return null,
            msLeft = (fields["msLeft"] as? Number)?.toLong() ?: return null,
        )
        return SprintEntry.Played(
            score = int(result["score"]) ?: return null,
            results = sprintResults(result) ?: return null,
            isFinished = result["finished"] == true,
        )
    }

    private fun sprintResults(data: Map<*, *>): SprintResults? =
        SprintResults(scores = scores(data) ?: return null, topTiles = numbers(data["topTiles"]) ?: return null)

    /** From the reply to joining a game of Sudoku Mini, or sending the full board. */
    fun sudokuEntry(reply: Any?): SudokuEntry? {
        val fields = reply as? Map<*, *> ?: return null
        val result = fields["result"] as? Map<*, *> ?: return SudokuEntry.Start(
            puzzle = SudokuMini.digits(fields["puzzle"] as? String) ?: return null,
            seconds = int(fields["seconds"]) ?: return null,
        )
        return SudokuEntry.Played(results = sudokuResults(result) ?: return null, isFinished = result["finished"] == true)
    }

    private fun sudokuResults(data: Map<*, *>): SudokuResults? = SudokuResults(
        solution = SudokuMini.digits(data["solution"] as? String) ?: return null,
        puzzle = SudokuMini.digits(data["puzzle"] as? String) ?: return null,
        seconds = numbers(data["seconds"]) ?: return null,
        mistakes = numbers(data["mistakes"]) ?: return null,
        hints = numbers(data["hints"]) ?: return null,
    )

    /** From any reply of playQuickDraw. */
    fun drawReply(reply: Any?): DrawReply? {
        val fields = reply as? Map<*, *> ?: return null
        return DrawReply(
            now = (fields["now"] as? Number)?.toLong() ?: return null,
            round = int(fields["round"]) ?: return null,
            word = fields["word"] as? String,
            isCorrect = fields["correct"] as? Boolean,
        )
    }

    private fun drawLive(data: Map<*, *>?): DrawLive? = DrawLive(
        phase = DrawLive.Phase.entries.firstOrNull { it.wire == data?.get("phase") } ?: return null,
        round = int(data?.get("round")) ?: return null,
        rounds = int(data?.get("rounds")) ?: return null,
        scores = numbers(data?.get("scores")) ?: return null,
        drawerId = data?.get("drawerId") as? String,
        endsAt = millis(data?.get("endsAt")) ?: 0,
        lengths = (data?.get("lengths") as? List<*>).orEmpty().mapNotNull(::int),
        word = data?.get("word") as? String,
        winnerId = data?.get("winnerId") as? String,
        points = numbers(data?.get("points")).orEmpty(),
        lobby = (data?.get("lobby") as? Map<*, *>)?.let { DrawLobby(it["host"] as? String, strings(it["here"]).orEmpty()) },
    )

    internal fun millis(value: Any?): Long? = (value as? Timestamp)?.toDate()?.time

    fun strokeFields(part: StrokePart): Map<String, Any> = mapOf(
        "round" to part.round, "stroke" to part.stroke, "part" to part.part, "color" to part.color.wire, "points" to part.points,
    )

    /** Null for a line no app would send: the rules can't look at each point. */
    fun strokePart(data: Map<*, *>): StrokePart? = StrokePart(
        round = int(data["round"]) ?: return null,
        stroke = int(data["stroke"]) ?: return null,
        part = int(data["part"]) ?: return null,
        color = DrawColor.entries.firstOrNull { it.wire == data["color"] } ?: return null,
        points = (data["points"] as? List<*>)?.map { int(it)?.takeIf { at -> at in 0..QuickDraw.CANVAS_SIZE } ?: return null }
            ?.takeIf { it.size >= 2 && it.size % 2 == 0 } ?: return null,
    )

    fun draftFields(round: Int, text: String): Map<String, Any> = mapOf("round" to round, "text" to text)

    fun guessDraft(uid: String, data: Map<*, *>): GuessDraft? =
        (data["text"] as? String)?.takeIf { it.isNotBlank() }?.let { GuessDraft(uid, it) }

    fun wrongGuess(id: String, data: Map<*, *>): WrongGuess? = WrongGuess(
        id = id,
        uid = data["uid"] as? String ?: return null,
        text = data["text"] as? String ?: return null,
        at = millis(data["createdAt"]),
    )

    /** From `results/current` of any kind of game. */
    fun results(data: Map<*, *>): GameResults? = when {
        // Before Word Guess, which has patterns as well.
        "groups" in data -> linksResults(data)
        "patterns" in data -> wordGuessResults(data)
        "questions" in data -> triviaResults(data)
        "bestWords" in data -> wordHuntResults(data)
        "topTiles" in data -> sprintResults(data)
        "solution" in data -> sudokuResults(data)
        "rounds" in data -> scores(data)?.let { QuickDrawResults(it, int(data["rounds"]) ?: return null) }
        else -> gemBlitzResults(data)
    }

    private fun gemBlitzResults(data: Map<*, *>): GemBlitzResults? = scores(data)?.let(::GemBlitzResults)

    private fun scores(data: Map<*, *>): Map<String, Int>? = numbers(data["scores"])

    /** Of each person. */
    private fun numbers(value: Any?): Map<String, Int>? = (value as? Map<*, *>)
        ?.entries?.associate { (uid, number) -> (uid as? String ?: return null) to (int(number) ?: return null) }

    private fun triviaResults(data: Map<*, *>): TriviaResults? {
        val questions = data["questions"] as? List<*> ?: return null
        return TriviaResults(
            questions = questions.map {
                val fields = it as? Map<*, *>
                val (text, choices) = question(fields) ?: return null
                val answer = int(fields?.get("answer"))?.takeIf(choices.indices::contains) ?: return null
                AnsweredTriviaQuestion(text, choices, answer)
            },
            scores = scores(data) ?: return null,
        )
    }

    /** Whole numbers are Int from the functions and Long from Firestore. */
    private fun int(value: Any?): Int? = (value as? Number)?.toInt()

    private fun wordGuessResults(data: Map<*, *>): WordGuessResults? {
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
        val kinds = listOf(
            WordGuess.KIND, Trivia.KIND, GemBlitz.KIND, WordHunt.KIND, Links.KIND, Sprint2048.KIND, SudokuMini.KIND,
            WordBomb.KIND,
            QuickDraw.KIND,
        )
        if (data["kind"] !in kinds) return null
        val status = (data["status"] as? String)?.takeIf { it == "open" || it == "finished" } ?: return null
        return ChatGame(
            isFinished = status == "finished",
            playerIds = strings(data["playerIds"]) ?: return null,
            playedIds = strings(data["playedIds"]) ?: return null,
            bomb = if (data["kind"] == WordBomb.KIND) bomb(data["bomb"]) ?: return null else null,
            live = if (data["kind"] == QuickDraw.KIND) drawLive(data["live"] as? Map<*, *>) ?: return null else null,
        )
    }

    private fun long(value: Any?): Long? = (value as? Number)?.toLong()

    private fun bomb(value: Any?): BombState? {
        val data = value as? Map<*, *> ?: return null
        return BombState(
            round = int(data["round"]) ?: return null,
            circle = strings(data["circle"]) ?: return null,
            players = strings(data["players"]) ?: return null,
            lives = numbers(data["lives"]) ?: return null,
            turn = int(data["turn"]) ?: return null,
            now = if (data["phase"] == "round") {
                BombTurn(
                    uid = data["turnUid"] as? String ?: return null,
                    combo = data["combo"] as? String ?: return null,
                    startsAt = long(data["startsAt"]) ?: return null,
                    endsAt = long(data["endsAt"]) ?: return null,
                )
            } else {
                null
            },
            usedWords = strings(data["usedWords"]) ?: return null,
            last = bombEvent(data["last"]),
            winner = data["winner"] as? String,
            wins = numbers(data["wins"]) ?: return null,
            host = data["host"] as? String,
        )
    }

    private fun bombEvent(value: Any?): BombEvent? {
        val event = value as? Map<*, *>
        val uid = event?.get("uid") as? String ?: return null
        return when (event["kind"]) {
            "word" -> (event["word"] as? String)?.let { BombEvent.Found(uid, it) }
            "boom" -> (event["combo"] as? String)?.let { BombEvent.Boom(uid, it) }
            else -> null
        }
    }

    /** From the `game` map of a message. */
    fun cardKind(value: Any?): GameKind? {
        val game = value as? Map<*, *>
        return when (game?.get("kind")) {
            WordGuess.KIND -> GameKind.WordGuessGame
            GemBlitz.KIND -> GameKind.GemBlitzGame
            WordHunt.KIND -> GameKind.WordHuntGame
            Links.KIND -> GameKind.LinksGame
            Sprint2048.KIND -> GameKind.SprintGame
            SudokuMini.KIND -> GameKind.SudokuGame
            WordBomb.KIND -> GameKind.WordBombGame
            QuickDraw.KIND -> GameKind.QuickDrawGame
            Trivia.KIND -> TriviaLevel.fromWire(game["level"])?.let { GameKind.TriviaGame(it) }
            else -> null
        }
    }
}
