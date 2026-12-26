package com.ktw.circumvent

import com.ktw.circumvent.data.GameSounds
import com.ktw.circumvent.model.BombEvent
import com.ktw.circumvent.model.BombState
import com.ktw.circumvent.model.BombTurn
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.DrawLive
import com.ktw.circumvent.model.DrawLive.Phase
import com.ktw.circumvent.ui.LiveGameSounds
import com.ktw.circumvent.util.GameSound
import com.ktw.circumvent.util.GameTones
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class LiveGameSoundsTest {
    private val turn = BombTurn("ben", "er", 0, 10_000)
    private val round = BombState(round = 1, turn = 4, now = turn, last = BombEvent.Found("ann", "station"))
    private val boom = BombEvent.Boom("ben", "er")

    @Test
    fun everythingThatHappensToTheBomb() {
        assertEquals(listOf(GameSound.PASS), LiveGameSounds.ofBomb(round.copy(turn = 3), round))
        assertEquals(listOf(GameSound.BOOM), LiveGameSounds.ofBomb(round, round.copy(turn = 5, last = boom)))
        val over = round.copy(turn = 5, now = null, last = boom, winner = "ann")
        assertEquals(listOf(GameSound.BOOM, GameSound.WIN), LiveGameSounds.ofBomb(round, over))
        assertEquals(listOf(GameSound.BOOM), LiveGameSounds.ofBomb(round, over.copy(winner = null)))
        assertEquals(listOf(GameSound.ROUND_START), LiveGameSounds.ofBomb(over, BombState(round = 2, turn = 6, now = turn)))
        // Opening the game, someone coming in, and the end of the game.
        assertEquals(emptyList<GameSound>(), LiveGameSounds.ofBomb(null, over))
        assertEquals(emptyList<GameSound>(), LiveGameSounds.ofBomb(round, round.copy(circle = listOf("cat"))))
        assertEquals(emptyList<GameSound>(), LiveGameSounds.ofBomb(over, null))
    }

    @Test
    fun theFuseTicksFasterAndFaster() {
        val gaps = (0L..15_000L step 500).map(LiveGameSounds::tickEvery)
        assertEquals(gaps.sorted(), gaps)
        assertEquals(1_000L, gaps.last())
        assertTrue(gaps.first() in 80..150)
        assertEquals(GameSound.TICK, LiveGameSounds.tick(turn, 3_600))
        assertEquals(GameSound.HURRY_TICK, LiveGameSounds.tick(turn, 3_400))
    }

    @Test
    fun everythingThatHappensInQuickDraw() {
        fun game(phase: Phase, round: Int, winner: String? = null, isFinished: Boolean = false, scores: Map<String, Int> = emptyMap()) =
            ChatGame(playedIds = listOf("ann", "ben"), isFinished = isFinished, live = DrawLive(phase, round, 10, scores, winnerId = winner))
        val drawing = game(Phase.DRAWING, 1)
        val guessed = game(Phase.REVEAL, 1, winner = "ann")
        assertEquals(GameSound.ROUND_START, LiveGameSounds.ofDrawing(game(Phase.WAITING, 0), drawing))
        assertEquals(GameSound.CORRECT, LiveGameSounds.ofDrawing(drawing, guessed))
        assertNull(LiveGameSounds.ofDrawing(drawing, game(Phase.REVEAL, 1)))
        assertEquals(GameSound.ROUND_START, LiveGameSounds.ofDrawing(guessed, game(Phase.DRAWING, 2)))
        assertNull(LiveGameSounds.ofDrawing(guessed, game(Phase.WAITING, 1)))
        val over = game(Phase.WAITING, 10, isFinished = true, scores = mapOf("ann" to 90))
        assertEquals(GameSound.WIN, LiveGameSounds.ofDrawing(guessed, over))
        assertNull(LiveGameSounds.ofDrawing(guessed, game(Phase.WAITING, 10, isFinished = true)))
        assertNull(LiveGameSounds.ofDrawing(over, over.copy(playerIds = listOf("ann"))))
        assertNull(LiveGameSounds.ofDrawing(null, drawing))
    }

    @Test
    fun everySoundIsCleanAndAsLoudAsItShouldBe() {
        GameSound.entries.forEach { sound ->
            val samples = GameTones.render(sound)
            assertEquals(sound.name, sound.seconds * GameTones.SAMPLE_RATE, samples.size.toDouble(), 1.0)
            assertEquals(sound.name, sound.loudness * Short.MAX_VALUE, samples.maxOf { abs(it.toInt()) }.toDouble(), 700.0)
            // A jump at either end would crackle.
            assertTrue(sound.name, abs(samples.first().toInt()) < 100 && abs(samples.last().toInt()) < 100)
        }
        assertArrayEquals(GameTones.render(GameSound.BOOM), GameTones.render(GameSound.BOOM))
    }

    @Test
    fun theButtonTurnsThemOffAndIsRemembered() {
        val played = mutableListOf<GameSound>()
        var stored: Boolean? = null
        val sounds = GameSounds(
            object : GameSounds.Player {
                override fun play(sound: GameSound) { played += sound }
                override fun release() = Unit
            },
            isOn = true,
        ) { stored = it }
        sounds.play(GameSound.PASS)
        sounds.turn(false)
        sounds.play(GameSound.BOOM)
        assertFalse(sounds.isOn)
        assertEquals(false, stored)
        sounds.turn(true)
        sounds.play(GameSound.WIN)
        assertEquals(true, stored)
        assertEquals(listOf(GameSound.PASS, GameSound.WIN), played)
    }
}
