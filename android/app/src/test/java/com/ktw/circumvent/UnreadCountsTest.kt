package com.ktw.circumvent

import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.followUnreadCounts
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.ui.SessionState
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.UnreadSpan
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class UnreadCountsTest {
    private val unread = Chat(
        id = "c1",
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1,
        updatedAtEpochMs = 50,
        lastMessageSenderId = "bob",
        lastMessageAtEpochMs = 50,
        lastReadAtEpochMs = mapOf("alice" to 40),
    )

    private fun message(at: Long, from: String = "bob", type: MessageType = MessageType.TEXT) =
        Message(id = "m$at", chatId = "c1", senderId = from, type = type, createdAtEpochMs = at)

    @Test
    fun countsWhatOthersWroteSinceTheLastVisit() {
        val messages = listOf(message(40), message(41), message(42, type = MessageType.MEMBER_ADDED), message(43))
        assertEquals(2, ReadReceiptLogic.unreadCount(messages, 40, "alice"))
        assertEquals(3, ReadReceiptLogic.unreadCount(messages, null, "alice"))
        // Written on another device, which had shown what was above.
        assertEquals(1, ReadReceiptLogic.unreadCount(listOf(message(41), message(42, "alice"), message(43)), 40, "alice"))
        assertEquals(0, ReadReceiptLogic.unreadCount(emptyList(), 40, "alice"))
    }

    @Test
    fun onlyUnreadMessagesAreCounted() {
        assertEquals(UnreadSpan("c1", 40), ReadReceiptLogic.unreadSpan(unread, "alice"))
        assertEquals(UnreadSpan("c1", null), ReadReceiptLogic.unreadSpan(unread.copy(lastReadAtEpochMs = emptyMap()), "alice"))
        val read = unread.copy(lastReadAtEpochMs = mapOf("alice" to 50))
        assertNull(ReadReceiptLogic.unreadSpan(read, "alice"))
        // Marked as unread: a dot, also when they wrote last.
        val marked = read.copy(markedUnreadAtEpochMs = mapOf("alice" to 60))
        assertNull(ReadReceiptLogic.unreadSpan(marked, "alice"))
        val own = unread.copy(lastMessageSenderId = "alice", markedUnreadAtEpochMs = mapOf("alice" to 60))
        assertNull(ReadReceiptLogic.unreadSpan(own, "alice"))
        // New messages after marking it.
        assertEquals(UnreadSpan("c1", 50), ReadReceiptLogic.unreadSpan(marked.copy(lastMessageAtEpochMs = 70), "alice"))
    }

    @Test
    fun anOldCountNeverComesBack() {
        val session = SessionState(uid = "alice").withUnreadCount(UnreadSpan("c1", 40), 3)
        assertEquals(3, session.unreadCount(unread))
        val read = unread.copy(lastReadAtEpochMs = mapOf("alice" to 60))
        assertEquals(0, session.unreadCount(read))
        assertEquals(0, session.unreadCount(read.copy(markedUnreadAtEpochMs = mapOf("alice" to 70))))
        assertEquals(0, session.unreadCount(read.copy(lastMessageAtEpochMs = 80)))
        val later = session.withUnreadCount(UnreadSpan("c1", 60), 1)
        assertEquals(mapOf(UnreadSpan("c1", 60) to 1), later.unreadCounts)
    }

    @Test
    fun badgeText() {
        assertEquals(listOf("1", "99", "99+"), listOf(1, 99, 100).map(ReadReceiptLogic::unreadBadgeText))
        assertEquals(
            listOf("Unread", "1 unread message", "2 unread messages", "More than 99 unread messages"),
            listOf(0, 1, 2, 100).map(ReadReceiptLogic::unreadBadgeLabel),
        )
    }

    @Test
    fun listensOnlyToWhatIsWanted() = runTest {
        val a = UnreadSpan("a", 1)
        val b = UnreadSpan("b", 1)
        val counts = mapOf(a to MutableStateFlow(1), b to MutableStateFlow(5))
        val log = mutableListOf<String>()
        val shown = mutableMapOf<UnreadSpan, Int>()
        val wanted = MutableStateFlow(setOf(a))
        val job = backgroundScope.launch {
            followUnreadCounts(
                wanted,
                observe = { span ->
                    counts.getValue(span).let { flow -> flow.map<Int, Reading<Int>> { Reading.Value(it, fromCache = false) } }
                        .onStart { log += "+${span.chatId}" }
                        .onCompletion { log += "-${span.chatId}" }
                },
                onChange = { span, count -> shown[span] = count },
            )
        }
        runCurrent()
        counts.getValue(a).value = 2
        runCurrent()
        assertEquals(mapOf(a to 2), shown)

        // Another one doesn't start the first anew.
        wanted.value = setOf(a, b)
        runCurrent()
        assertEquals(listOf("+a", "+b"), log)
        wanted.value = setOf(b)
        runCurrent()
        assertEquals(listOf("+a", "+b", "-a"), log)
        assertEquals(5, shown[b])

        // The list left the screen.
        job.cancel()
        runCurrent()
        assertEquals(listOf("+a", "+b", "-a", "-b"), log)
    }
}
