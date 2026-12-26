package com.ktw.circumvent.util

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.tanh
import kotlin.random.Random

/**
 * The sounds of live games. Each is worked out by [render], so the app carries no sound files.
 *
 * @param loudness The highest peak, of 1. What is heard often is quieter.
 */
enum class GameSound(val seconds: Double, val loudness: Double) {
    /** The fuse, or the last seconds. */
    TICK(0.05, 0.4),

    /** The same once it gets close. */
    HURRY_TICK(0.05, 0.55),

    /** A word was good, so the bomb moves on. */
    PASS(0.22, 0.6),

    /** A word wasn't good. */
    REJECT(0.26, 0.45),
    BOOM(1.5, 0.95),
    ROUND_START(0.5, 0.55),

    /** Someone guessed the drawing. */
    CORRECT(0.7, 0.6),

    /** Someone won a round of Word Bomb, or a game. */
    WIN(1.5, 0.7),
}

/** Makes the sounds of [GameSound] as 16-bit samples on one channel. */
object GameTones {
    const val SAMPLE_RATE = 48_000

    fun render(sound: GameSound): ShortArray {
        val wave = Wave((sound.seconds * SAMPLE_RATE).toInt())
        when (sound) {
            GameSound.TICK -> wave.click(1_500.0)
            GameSound.HURRY_TICK -> wave.click(2_300.0)
            GameSound.PASS -> {
                wave.chime(0.0, D5, decay = 0.05)
                wave.chime(0.07, A5, decay = 0.05)
            }
            GameSound.REJECT -> {
                wave.buzz(0.0, 0.09, 175.0)
                wave.buzz(0.12, 0.13, 140.0)
            }
            GameSound.BOOM -> wave.explosion()
            GameSound.ROUND_START -> {
                wave.chime(0.0, G4, decay = 0.1)
                wave.chime(0.12, D5, decay = 0.13)
            }
            GameSound.CORRECT -> {
                wave.chime(0.0, C5, decay = 0.12)
                wave.chime(0.08, E5, decay = 0.12)
                wave.chime(0.16, G5, decay = 0.17)
            }
            GameSound.WIN -> {
                listOf(C5, E5, G5).forEachIndexed { index, note -> wave.chime(index * 0.12, note, decay = 0.12) }
                listOf(C5, E5, G5, C6).forEach { wave.chime(0.42, it, decay = 0.32) }
            }
        }
        return wave.samples(sound.loudness)
    }

    private const val G4 = 392.0
    private const val C5 = 523.25
    private const val D5 = 587.33
    private const val E5 = 659.26
    private const val G5 = 783.99
    private const val A5 = 880.0
    private const val C6 = 1_046.5
}

private class Wave(size: Int) {
    private val values = DoubleArray(size)

    /** Adds [value] from [start] on, by the seconds since then. */
    private inline fun add(start: Double, value: (Double) -> Double) {
        val first = (start * GameTones.SAMPLE_RATE).toInt()
        for (index in first until values.size) values[index] += value((index - first).toDouble() / GameTones.SAMPLE_RATE)
    }

    private fun turn(frequency: Double, time: Double) = sin(2 * PI * frequency * time)

    /** Knocks on wood. */
    fun click(pitch: Double) = add(0.0) { time ->
        attack(time, 0.001) * exp(-time / 0.007) * (turn(pitch, time) + 0.4 * turn(pitch * 2.7, time))
    }

    /** A small bell. Its high tones fade first. */
    fun chime(start: Double, pitch: Double, decay: Double) = add(start) { time ->
        attack(time, 0.004) * (
            exp(-time / decay) * turn(pitch, time) +
                0.35 * exp(-time / (decay * 0.6)) * turn(pitch * 2, time) +
                0.12 * exp(-time / (decay * 0.3)) * turn(pitch * 3, time)
            )
    }

    /** With overtones, because a phone's speaker can't play anything this low. */
    fun buzz(start: Double, length: Double, pitch: Double) = add(start) { time ->
        if (time >= length) 0.0 else attack(time, 0.004) * attack(length - time, 0.03) * tanh(3 * turn(pitch, time))
    }

    /** Noise that gets duller while it fades, over a falling thump. The same every time. */
    fun explosion() {
        val random = Random(7)
        var once = 0.0
        var twice = 0.0
        var phase = 0.0
        add(0.0) { time ->
            val cutoff = 250 + 5_000 * exp(-time / 0.14)
            val share = 1 - exp(-2 * PI * cutoff / GameTones.SAMPLE_RATE)
            once += share * (random.nextDouble(-1.0, 1.0) - once)
            twice += share * (once - twice)
            phase += (45 + 130 * exp(-time / 0.09)) / GameTones.SAMPLE_RATE
            val thump = sin(2 * PI * phase) * exp(-time / 0.3)
            // Pushed past its limit, which also makes the thump heard on small speakers.
            attack(time, 0.002) * tanh(2.5 * (thump + 2.2 * twice * exp(-time / 0.4)))
        }
    }

    /** From 0 to 1 in [length] seconds, so nothing begins or ends with a crackle. */
    private fun attack(time: Double, length: Double) = min(1.0, time / length).pow(2)

    fun samples(loudness: Double): ShortArray {
        val fade = GameTones.SAMPLE_RATE / 100
        val peak = values.maxOf { abs(it) }
        return ShortArray(values.size) { index ->
            val end = min(1.0, (values.size - 1 - index).toDouble() / fade)
            (values[index] / peak * loudness * end * Short.MAX_VALUE).toInt().toShort()
        }
    }
}
