package com.ktw.circumvent

import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.UnreadJump
import com.ktw.circumvent.util.UnreadJump.Position
import com.ktw.circumvent.util.UnreadJump.Row
import com.ktw.circumvent.util.UnreadJump.Spot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The same cases as UnreadJumpTests.swift in the iPhone app. */
class UnreadJumpTest {
    private fun message(at: Int, from: String = "ann", type: MessageType = MessageType.TEXT) =
        Message(id = "m$at", chatId = "c", senderId = from, type = type, text = "hi", createdAtEpochMs = at.toLong())

    private fun messages(range: IntRange) = range.map { message(it) }

    private fun UnreadJump.with(messages: List<Message>, hasOlder: Boolean = false) =
        messagesChanged(messages, hasOlder, "me")

    /** Came back at 100, having read up to [readAt]. */
    private fun jump(readAt: Long?, messages: List<Message>, hasOlder: Boolean = false) =
        UnreadJump().cameBack(readAt, 100).with(messages, hasOlder)

    /** Rows of 100 pixels, the first one at [top]. */
    private fun rows(ids: List<String>, top: Int = 0) =
        ids.withIndex().associate { (index, id) -> id to Row(top + index * 100, top + index * 100 + 100) }

    @Test
    fun findsLastReadAndFirstUnread() {
        val jump = jump(2, messages(1..6))
        assertEquals(Spot("m2", "m3", "m6", isLoaded = true), jump.spot)
        assertEquals("m3", jump.dividerId)
        assertTrue(jump.isWaiting)
    }

    @Test
    fun nothingUnreadOrNeverRead() {
        assertNull(jump(9, messages(1..6)).spot)
        assertNull(jump(null, messages(1..6)).spot)
        assertFalse(jump(9, emptyList()).isWaiting)
    }

    @Test
    fun messagesThatArriveWhileThereDoNotCount() {
        assertNull(jump(50, listOf(message(10), message(101), message(102))).spot)
        assertEquals("m60", jump(50, listOf(message(10), message(60), message(101))).spot?.newestUnreadId)
    }

    @Test
    fun ownMessageMeansEverythingAboveWasRead() {
        val mine = message(3, from = "me")
        assertEquals("m4", jump(1, listOf(message(1), message(2), mine, message(4))).dividerId)
        assertNull(jump(1, listOf(message(1), message(2), mine)).spot)
        // Sent after coming back: the spot stays.
        assertEquals("m2", jump(1, listOf(message(1), message(2), message(101, from = "me"))).dividerId)
    }

    @Test
    fun systemMessagesAreNotUnread() {
        val added = message(2, from = "system", type = MessageType.MEMBER_ADDED)
        assertNull(jump(1, listOf(message(1), added)).spot)
        assertEquals(Spot("m2", "m3", "m3", isLoaded = true), jump(1, listOf(message(1), added, message(3))).spot)
    }

    @Test
    fun lastReadMessageNotLoadedYet() {
        val partial = messages(10..20)
        val jump = jump(2, partial, hasOlder = true)
        assertEquals(false, jump.spot?.isLoaded)
        assertNull(jump.dividerId)
        assertEquals(Position.ABOVE, jump.position(partial, rows(partial.map { it.id }), 500))

        val loaded = jump.with(messages(1..20), hasOlder = true)
        assertEquals("m3", loaded.dividerId)
        assertEquals("m2", loaded.spot?.lastReadId)
    }

    @Test
    fun wholeChatUnread() {
        assertEquals(Spot(null, "m1", "m2", isLoaded = true), jump(0, messages(1..2)).spot)
    }

    @Test
    fun visitedUntilMoreMissedMessagesLoad() {
        val jump = jump(2, messages(1..4)).visited()
        assertFalse(jump.isWaiting)
        assertEquals("m3", jump.dividerId)
        // One that arrives now changes nothing.
        assertFalse(jump.with(messages(1..4) + message(101)).isWaiting)
        // The server had more than the copy on this phone.
        assertTrue(jump.with(messages(1..30)).isWaiting)
    }

    @Test
    fun comingBackAgain() {
        val all = messages(1..4) + message(150)
        // Not visited yet: the old spot stays, though everything is marked read by now.
        val stillWaiting = jump(2, messages(1..4)).cameBack(100, 200).with(all)
        assertEquals("m3", stillWaiting.dividerId)
        assertTrue(stillWaiting.isWaiting)

        val nothingNew = stillWaiting.visited().cameBack(160, 300).with(all)
        assertEquals("m3", nothingNew.dividerId)
        assertFalse(nothingNew.isWaiting)

        val missedOne = nothingNew.with(all + message(250))
        assertEquals("m250", missedOne.dividerId)
        assertTrue(missedOne.isWaiting)
    }

    @Test
    fun position() {
        val all = messages(1..20)
        val ids = all.map { it.id }
        val jump = jump(5, all)
        fun position(firstRow: Int, top: Int = 0) =
            jump.position(all, rows(ids.drop(firstRow - 1).take(6), top), 500)
        assertEquals(Position.ABOVE, position(firstRow = 12))
        assertEquals(Position.ABOVE, position(firstRow = 6, top = -50))
        assertEquals(Position.ON_SCREEN, position(firstRow = 5, top = -50))
        assertEquals(Position.ON_SCREEN, position(firstRow = 6))
        assertEquals(Position.ON_SCREEN, position(firstRow = 1))
        assertEquals(Position.UNKNOWN, jump.position(all, emptyMap(), 500))
        assertEquals(Position.BELOW, jump(15, all).position(all, rows(ids.take(5)), 500))
    }
}
