package com.ktw.circumvent

import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.MessageMenuPlacement
import com.ktw.circumvent.util.MessageMenuPlacement.Anchor
import com.ktw.circumvent.util.MessageMenuPlacement.Box
import com.ktw.circumvent.util.MessageMenuPlacement.Point
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MessageMenuTest {
    private val area = Box(10, 50, 390, 750)

    private fun origin(message: Box?, right: Boolean = false, width: Int = 200, height: Int = 150): Point =
        MessageMenuPlacement.origin(width, height, message, area, gap = 10, alignsRight = right)

    @Test
    fun opensBelowTheMessageOnItsSide() {
        assertEquals(Point(20, 150), origin(Box(20, 100, 120, 140)))
        assertEquals(Point(180, 150), origin(Box(300, 100, 380, 140), right = true))
    }

    @Test
    fun opensAboveAMessageAtTheBottom() {
        assertEquals(Point(20, 510), origin(Box(20, 670, 120, 740)))
    }

    @Test
    fun coversTheEndWithMoreRoomOfAVeryLongMessage() {
        assertEquals(600, origin(Box(20, 50, 300, 700)).y)
        assertEquals(50, origin(Box(20, 120, 300, 750)).y)
    }

    @Test
    fun staysOnScreen() {
        // Short messages: the menu is wider than the message.
        assertEquals(10, origin(Box(20, 100, 60, 140), right = true).x)
        assertEquals(190, origin(Box(340, 100, 380, 140)).x)
        // As large as the area allows.
        assertEquals(Point(10, 50), origin(Box(20, 300, 120, 340), width = 380, height = 700))
    }

    @Test
    fun centersWithoutAMessage() {
        assertEquals(Point(100, 325), origin(null))
        assertEquals(Point(100, 325), origin(Box(20, 100, 120, 100)))
    }

    @Test
    fun growsOutOfTheMessage() {
        fun anchor(message: Box?, right: Boolean = false, width: Int = 200): Anchor =
            MessageMenuPlacement.growthAnchor(width, 150, origin(message, right), message, right)
        // Below the message, so from above the menu, on the message's side.
        assertEquals(Anchor(0f, -0.2f), anchor(Box(20, 100, 120, 140)))
        assertEquals(Anchor(1f, -0.2f), anchor(Box(300, 100, 380, 140), right = true))
        assertEquals(Anchor(0.5f, 0.5f), anchor(null))
        assertEquals(Anchor(0.5f, 0.5f), anchor(Box(20, 100, 120, 140), width = 0))
    }

    @Test
    fun copiesOnlyTextMessages() {
        val message = Message("m", "c", "kraig", MessageType.TEXT, " Hi\nthere ", createdAtEpochMs = 1L)
        assertEquals("Hi\nthere", MessageHelpers.copyableText(message))
        assertNull(MessageHelpers.copyableText(message.copy(text = "  ")))
        assertNull(MessageHelpers.copyableText(message.copy(text = null)))
        assertNull(MessageHelpers.copyableText(message.copy(type = MessageType.IMAGE)))
    }
}
