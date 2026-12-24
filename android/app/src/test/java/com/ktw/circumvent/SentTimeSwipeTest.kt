package com.ktw.circumvent

import com.ktw.circumvent.util.SentTimeSwipe
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SentTimeSwipeTest {
    @Test
    fun followsTheFingerOneWayOnly() {
        assertEquals(0f, SentTimeSwipe.offset(-40f, 72f))
        assertEquals(0f, SentTimeSwipe.offset(0f, 72f))
        assertEquals(40f, SentTimeSwipe.offset(40f, 72f))
        assertEquals(72f, SentTimeSwipe.offset(72f, 72f))
    }

    @Test
    fun givesWayLessPastTheTimes() {
        val offsets = (72..400 step 8).map { SentTimeSwipe.offset(it.toFloat(), 72f) }
        assertEquals(offsets.sorted(), offsets)
        assertTrue(offsets.last() < 72 * 1.4f)
    }

    @Test
    fun onlyAClearSidewaysDragStarts() {
        assertTrue(SentTimeSwipe.starts(10f, 2f))
        assertFalse(SentTimeSwipe.starts(-10f, 0f))
        assertFalse(SentTimeSwipe.starts(10f, 9f))
        assertFalse(SentTimeSwipe.starts(1f, -12f))
        assertFalse(SentTimeSwipe.starts(0f, 0f))
    }
}
