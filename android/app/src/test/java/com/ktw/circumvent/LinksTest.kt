package com.ktw.circumvent

import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.Links
import com.ktw.circumvent.model.LinksGroup
import com.ktw.circumvent.model.LinksLevel
import com.ktw.circumvent.model.LinksPattern
import com.ktw.circumvent.model.LinksResults
import com.ktw.circumvent.ui.GameCardState
import com.ktw.circumvent.ui.LinksTexts
import com.ktw.circumvent.ui.color
import com.ktw.circumvent.ui.toRgb
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The puzzle of the examples. */
@Suppress("UNCHECKED_CAST")
internal val linksGroups: List<LinksGroup> = (GameContract.links("results")["groups"] as List<Map<String, Any>>)
    .zip(LinksLevel.entries) { group, level -> LinksGroup(level, group["name"] as String, group["words"] as List<String>) }

@Suppress("UNCHECKED_CAST")
internal val linksWords = GameContract.links("newSecrets")["words"] as List<String>

internal fun linksPattern(vararg rows: String): LinksPattern = rows.map { LinksLevel.row(it)!! }

class LinksTest {
    private val names = mapOf("ann" to "Ann", "ben" to "Ben", "cat" to "Cat")
    private val solved = linksPattern("0000", "1111", "2222", "3333")
    private val halfway = linksPattern("0000", "1111", "2333", "2333", "2233", "2223")
    private val missed = linksPattern("0123", "0123", "0123", "0123")

    private fun results(vararg players: Pair<String, LinksPattern>, seconds: Map<String, Int> = emptyMap()) =
        LinksResults(linksGroups, players.toMap(), players.associate { (uid) -> uid to (seconds[uid] ?: 60) })

    private fun scores(results: LinksResults) = LinksTexts.scores(results.patterns.keys.toList(), results, names::get)

    @Test
    @Suppress("UNCHECKED_CAST")
    fun winnersAreTheSameAsOnTheServer() {
        for (example in GameContract.trivia("links")["winners"] as List<Map<String, Any>>) {
            val patterns = (example["patterns"] as Map<String, List<String>>).mapValues { linksPattern(*it.value.toTypedArray()) }
            val winners = Links.winners(listOf("ann", "ben"), LinksResults(linksGroups, patterns, example["seconds"] as Map<String, Int>))
            assertEquals(example["about"] as String, example["winners"], winners)
        }
    }

    @Test
    fun resultsSayTheSameAsTheNotification() {
        val texts = GameContract.links("resultTexts")
        assertEquals(texts["one"], LinksTexts.result(scores(results("ben" to halfway, "ann" to solved))))
        assertEquals(texts["two"], LinksTexts.result(scores(results("ann" to solved, "ben" to solved))))
        assertEquals(texts["three"], LinksTexts.result(scores(results("ann" to halfway, "ben" to halfway, "cat" to halfway))))
        assertEquals(texts["nobody"], LinksTexts.result(scores(results("ann" to missed))))
    }

    @Test
    fun scoresHaveTheBestFirst() {
        val scores = scores(results("ann" to missed, "ben" to solved, "cat" to solved, "dan" to halfway, seconds = mapOf("ben" to 125, "cat" to 61)))
        assertEquals(listOf("Cat", "Ben", "Someone", "Ann"), scores.map { it.name })
        assertEquals(listOf("4/4", "4/4", "2/4", "0/4"), scores.map { it.points })
        assertEquals(listOf("No mistakes, 1:01", "No mistakes, 2:05", "4 mistakes, 1:00", "4 mistakes, 1:00"), scores.map { it.detail })
        assertEquals("Cat found 4 of 4 groups with no mistakes in 1 minute 1 second, winner", scores.first().spoken)
        assertEquals("Ben found 4 of 4 groups with no mistakes in 2 minutes 5 seconds", scores[1].spoken)
    }

    @Test
    fun times() {
        assertEquals(listOf("0:00", "0:59", "10:00", "1:02:05"), listOf(0, 59, 600, 3725).map(LinksTexts::time))
        assertEquals(listOf("0 seconds", "10 minutes", "1 hour 2 minutes 5 seconds"), listOf(0, 600, 3725).map(LinksTexts::spokenTime))
    }

    @Test
    fun sharingGivesNoWordsAway() = assertEquals(
        "Four of a Kind 2/4\n\n🟨🟨🟨🟨\n🟩🟩🟩🟩\n🟦🟪🟪🟪\n🟦🟪🟪🟪\n🟦🟦🟪🟪\n🟦🟦🟦🟪",
        Links.shareText(halfway),
    )

    @Test
    fun blackIsReadableOnEveryColor() {
        for (level in LinksLevel.entries) {
            assertTrue("$level", level.color.toRgb().contrastWith(androidx.compose.ui.graphics.Color.Black.toRgb()) >= 7)
        }
    }

    @Test
    fun cardShowsScoresOnlyAtTheEnd() {
        val results = results("ann" to halfway, "ben" to solved)
        fun card(game: ChatGame) = GameCardState.of(GameKind.LinksGame, FollowedGame(game, results), "ann", names::get)
        val everyone = listOf("ann", "ben")
        assertEquals(GameCardState("1 person has played", action = "Continue"), card(ChatGame(playerIds = everyone, playedIds = listOf("ben"))))
        assertEquals(
            GameCardState("2 people have played. Waiting for the others.", action = "See Results"),
            card(ChatGame(playerIds = everyone, playedIds = everyone)),
        )
        val ended = card(ChatGame(isFinished = true, playerIds = everyone, playedIds = everyone))
        assertEquals("Ben won Four of a Kind with all 4 groups", ended.status)
        assertEquals(listOf("Ben" to true, "Ann" to false), ended.scores.map { it.name to it.isWinner })
    }
}
