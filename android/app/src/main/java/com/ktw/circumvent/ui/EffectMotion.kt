package com.ktw.circumvent.ui

import com.ktw.circumvent.model.MessageEffect
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** How long effects last, and how they move the messages. Without drawing, so it can be unit tested. */
internal object EffectMotion {
    /** How a message's bubble is changed. */
    data class Bubble(val scale: Float = 1f, val shiftDp: Float = 0f, val alpha: Float = 1f)

    /** When the slammed bubble hits the chat. */
    private const val SLAM_IMPACT = 0.22f

    /** In seconds. Zero for an effect that waits for a tap instead. */
    fun duration(effect: MessageEffect): Float = when (effect) {
        MessageEffect.CONFETTI -> 3.6f
        MessageEffect.BALLOONS -> 4.6f
        MessageEffect.FIREWORKS -> 3.8f
        MessageEffect.BOOM -> 1.4f
        MessageEffect.HEARTS -> 4f
        MessageEffect.KISS -> 4f
        MessageEffect.LASERS -> 3f
        MessageEffect.DISCO -> 3.4f
        MessageEffect.SHOUT -> 1.5f
        MessageEffect.SLAM -> 0.8f
        MessageEffect.SNOW -> 5f
        MessageEffect.STARS -> 3.5f
        MessageEffect.SPOTLIGHT -> 4f
        MessageEffect.INVISIBLE_INK -> 0f
    }

    /** From 0 to 1 at the start and back to 0 at the end. */
    fun fade(effect: MessageEffect, time: Float, seconds: Float = 0.4f): Float =
        min(time / seconds, (duration(effect) - time) / seconds).coerceIn(0f, 1f)

    /** @param maxScale What still fits on the screen. */
    fun bubble(effect: MessageEffect, time: Float, maxScale: Float): Bubble = when (effect) {
        MessageEffect.SHOUT -> {
            val loud = fade(effect, time, 0.25f)
            Bubble(1 + (maxScale - 1) * loud, shiftDp = 5 * loud * wave(time, 13f))
        }
        MessageEffect.SLAM -> if (time < SLAM_IMPACT) {
            val fall = (time / SLAM_IMPACT).let { it * it }
            Bubble(2.6f - 1.6f * fall, alpha = 0.2f + 0.8f * fall)
        } else {
            // Pressed in a little, then back.
            val after = time - SLAM_IMPACT
            Bubble(1 - 0.08f * exp(-9 * after) * max(0f, 1 - after / (duration(effect) - SLAM_IMPACT)))
        }
        else -> Bubble()
    }

    /** How far the whole chat is shaken to the side, in dp. */
    fun shakeDp(effect: MessageEffect, time: Float): Float = when (effect) {
        MessageEffect.BOOM -> shake(time, strength = 12f, seconds = 0.7f)
        MessageEffect.SLAM -> shake(time - SLAM_IMPACT, strength = 6f, seconds = 0.4f)
        else -> 0f
    }

    private fun shake(time: Float, strength: Float, seconds: Float): Float =
        if (time <= 0 || time >= seconds) 0f else strength * (1 - time / seconds) * wave(time, 11f)

    /** Calm on purpose: more than three flashes a second can cause seizures. */
    const val DISCO_COLORS_PER_SECOND = 1.6f

    fun wave(time: Float, perSecond: Float): Float = sin(2 * PI.toFloat() * perSecond * time)
}
