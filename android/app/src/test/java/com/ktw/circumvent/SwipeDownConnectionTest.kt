package com.ktw.circumvent

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.unit.Velocity
import com.ktw.circumvent.ui.SwipeDownConnection
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

class SwipeDownConnectionTest {
    private var closed = 0
    private val connection = SwipeDownConnection(threshold = 50f) { closed++ }

    private fun drag(y: Float, source: NestedScrollSource = NestedScrollSource.UserInput) {
        assertEquals("the list keeps the whole scroll", Offset.Zero, connection.onPreScroll(Offset(0f, y), source))
    }

    @Test
    fun swipeDownClosesOncePerSwipe() = runTest {
        drag(30f)
        assertEquals(0, closed)
        drag(30f)
        drag(100f)
        assertEquals(1, closed)

        connection.onPreFling(Velocity.Zero)
        drag(60f)
        assertEquals(2, closed)
    }

    @Test
    fun swipeUpDoesNotClose() {
        drag(-200f)
        assertEquals(0, closed)
    }

    @Test
    fun movingUpStartsTheCountAgain() {
        drag(40f)
        drag(-5f)
        drag(40f)
        assertEquals(0, closed)
    }

    @Test
    fun separateSmallMovesDoNotAddUp() = runTest {
        drag(40f)
        connection.onPreFling(Velocity.Zero)
        drag(40f)
        assertEquals(0, closed)
    }

    @Test
    fun flingDoesNotClose() {
        drag(500f, NestedScrollSource.SideEffect)
        assertEquals(0, closed)
    }
}
