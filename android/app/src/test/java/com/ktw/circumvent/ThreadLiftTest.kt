package com.ktw.circumvent

import com.ktw.circumvent.util.ThreadLift
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ThreadLiftTest {
    private fun full() = ThreadLift().apply { measured(1000f, null) }

    private fun ThreadLift.pushUp(by: Float) {
        touched(isAtBottom = !isOpen)
        afterScroll(consumed = 0f, left = -by)
    }

    @Test
    fun aChatOpensWithoutSpace() {
        assertEquals(0f, full().spaceBelow)
        assertFalse(full().isOpen)
    }

    @Test
    fun swipingOnAtTheBottomPushesTheMessagesUpAndBack() {
        val lift = full()
        lift.touched(isAtBottom = true)
        assertEquals(-300f, lift.afterScroll(0f, -300f))
        assertEquals(300f, lift.spaceBelow)
        assertEquals(100f, lift.beforeScroll(100f))
        assertEquals(200f, lift.spaceBelow)
        // The rest is for the list.
        assertEquals(200f, lift.beforeScroll(500f))
        assertEquals(0f, lift.spaceBelow)
    }

    @Test
    fun allMessagesCanLeaveTheScreenButNoFurther() {
        val lift = full()
        lift.touched(isAtBottom = true)
        assertEquals(-1000f, lift.afterScroll(0f, -5000f))
        assertEquals(1000f, lift.spaceBelow)
        assertEquals(0f, lift.afterScroll(0f, -10f))
    }

    @Test
    fun comingFromOlderMessagesStopsAtTheNewest() {
        val lift = full()
        lift.touched(isAtBottom = false)
        lift.afterScroll(consumed = -200f, left = -50f)
        assertFalse(lift.isOpen)

        // Also when the same finger went up from the bottom first.
        lift.touched(isAtBottom = true)
        lift.afterScroll(consumed = 200f, left = 0f)
        lift.afterScroll(consumed = -200f, left = -50f)
        lift.afterScroll(consumed = 0f, left = -50f)
        assertFalse(lift.isOpen)
    }

    @Test
    fun withoutATouchNothingOpens() {
        val lift = full()
        assertEquals(0f, lift.afterScroll(0f, -300f))
        assertFalse(lift.isOpen)
    }

    @Test
    fun aShortChatMovesRightAwayFromTheTop() {
        val lift = ThreadLift()
        lift.measured(1000f, 300f)
        assertEquals(0f, lift.spaceBelow)
        lift.pushUp(by = 10f)
        // 700 are free anyway.
        assertEquals(710f, lift.spaceBelow)
        lift.afterScroll(0f, -5000f)
        assertEquals(1000f, lift.spaceBelow)
        assertEquals(300f, lift.lift)
    }

    @Test
    fun aNewRowInAShortChatDoesNotMakeTheOthersJump() {
        val lift = ThreadLift()
        lift.measured(1000f, 300f)
        lift.pushUp(by = 100f)
        assertEquals(800f, lift.spaceBelow)
        lift.measured(1000f, 350f)
        assertEquals(800f, lift.spaceBelow)
        assertEquals(150f, lift.lift)
    }

    @Test
    fun aSmallPushGoesBackAndALargeOneStays() {
        val lift = full()
        lift.pushUp(by = 50f)
        assertTrue(lift.shouldClose(density = 1f))
        lift.pushUp(by = 50f)
        assertFalse(lift.shouldClose(density = 1f))
        assertTrue(lift.shouldClose(density = 3f))
    }

    @Test
    fun theKeyboardBringsTheMessagesBackButATypingLineDoesNot() {
        val lift = full()
        lift.pushUp(by = 500f)
        lift.measured(975f, null)
        assertFalse(lift.shouldClose(density = 1f))
        lift.measured(650f, null)
        assertTrue(lift.shouldClose(density = 1f))
    }

    @Test
    fun closingEndsInTheNormalPlace() {
        val lift = full()
        lift.pushUp(by = 1000f)
        var steps = 0
        while (lift.isOpen) {
            val before = lift.lift
            lift.closeStep(16f)
            assertTrue(lift.lift < before)
            steps++
        }
        assertEquals(0f, lift.spaceBelow)
        assertTrue("$steps", steps in 10..60)
    }
}
