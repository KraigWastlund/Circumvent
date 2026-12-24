package com.ktw.circumvent

import com.google.firebase.Timestamp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.MessageCursor
import com.ktw.circumvent.util.MessagePageSnapshot
import com.ktw.circumvent.util.MessagePager
import com.ktw.circumvent.util.MessageRange
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Stands in for Firestore: listeners on ranges of one chat's messages. */
private class FakeChat(count: Int) {
    private class Listener(val range: MessageRange, val onChange: (MessagePageSnapshot) -> Unit)

    /** Message number -> text. The number is also the time it was sent. */
    private val texts = (0 until count).associateWith { "$it" }.toSortedMap()

    /** Answer from the local copy only, until [confirm]. */
    var isOffline = false

    /** What the local copy has while offline; null means everything. */
    var localNumbers: Set<Int>? = null

    /** Messages of a kind this app version doesn't know. */
    var unreadable: Set<Int> = emptySet()
    var documentsRead = 0
        private set
    private val listeners = sortedMapOf<Int, Listener>()
    private var nextId = 0

    val ranges: List<MessageRange> get() = listeners.values.map { it.range }

    fun listen(range: MessageRange, onChange: (MessagePageSnapshot) -> Unit): () -> Unit {
        val id = nextId++
        listeners[id] = Listener(range, onChange)
        send(id)
        return { listeners.remove(id) }
    }

    fun set(number: Int, text: String) {
        texts[number] = text
        sendAll()
    }

    fun confirm() {
        isOffline = false
        sendAll()
    }

    private fun sendAll() = listeners.keys.toList().forEach(::send)

    private fun send(id: Int) {
        val listener = listeners[id] ?: return
        val local = localNumbers
        val known = texts.keys.filter { !isOffline || local == null || it in local }
        val numbers = when (val range = listener.range) {
            is MessageRange.Newest -> known.takeLast(range.limit)
            is MessageRange.From -> known.filter { it >= range.start.id.toInt() }
            is MessageRange.Before -> known.filter { it < range.end.id.toInt() }.takeLast(range.limit)
        }
        documentsRead += numbers.size
        listener.onChange(
            MessagePageSnapshot(
                messages = numbers.filter { it !in unreadable }.map { number ->
                    Message(
                        id = "$number",
                        chatId = "c",
                        senderId = "u",
                        type = MessageType.TEXT,
                        text = texts[number],
                        createdAtEpochMs = number * 1_000L,
                    )
                },
                documentCount = numbers.size,
                oldest = numbers.firstOrNull()?.let { MessageCursor("$it", Timestamp(it.toLong(), 0)) },
                isFromCache = isOffline,
            ),
        )
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class MessagePagerTest {
    private var loaded = MessagePager.Loaded()

    private val numbers: List<Int> get() = loaded.messages.map { it.id.toInt() }

    private fun TestScope.startPager(chat: FakeChat) = MessagePager(
        scope = backgroundScope,
        newestPageSize = 5,
        olderPageSize = 10,
        cacheFallbackMs = 3_000,
        listen = chat::listen,
        onChange = { loaded = it },
    ).also { it.start() }

    @Test
    fun openingReadsOnlyTheNewestMessages() = runTest {
        val chat = FakeChat(1_500)
        startPager(chat)
        assertEquals((1_495 until 1_500).toList(), numbers)
        assertTrue(loaded.hasOlder)
        assertEquals(5, chat.documentsRead)
    }

    @Test
    fun loadsOlderPagesUntilTheBeginning() = runTest {
        val chat = FakeChat(28)
        val pager = startPager(chat)
        pager.loadOlder()
        assertEquals((13 until 28).toList(), numbers)
        pager.loadOlder()
        assertEquals((3 until 28).toList(), numbers)
        assertTrue(loaded.hasOlder)
        pager.loadOlder()
        assertEquals((0 until 28).toList(), numbers)
        assertFalse(loaded.hasOlder)
        assertEquals(3, loaded.olderPageCount)
        pager.loadOlder()
        assertEquals(4, chat.ranges.size)
    }

    @Test
    fun beginningOnAPageBoundaryIsFound() = runTest {
        val pager = startPager(FakeChat(15))
        pager.loadOlder()
        assertTrue(loaded.hasOlder)
        pager.loadOlder()
        assertEquals((0 until 15).toList(), numbers)
        assertFalse(loaded.hasOlder)
    }

    @Test
    fun shortAndEmptyChatsHaveNothingOlder() = runTest {
        startPager(FakeChat(0))
        assertFalse(loaded.hasOlder)
        val chat = FakeChat(3)
        startPager(chat)
        assertFalse(loaded.hasOlder)
        // Growing past a page doesn't mean there is something older.
        for (number in 3 until 9) chat.set(number, "new")
        assertEquals((0 until 9).toList(), numbers)
        assertFalse(loaded.hasOlder)
    }

    @Test
    fun newMessagesKeepEveryLoadedMessage() = runTest {
        val chat = FakeChat(30)
        val pager = startPager(chat)
        for (number in 30 until 42) chat.set(number, "new")
        assertEquals((25 until 42).toList(), numbers)
        pager.loadOlder()
        assertEquals((15 until 42).toList(), numbers)
        chat.set(42, "new")
        assertEquals((15 until 43).toList(), numbers)
    }

    @Test
    fun changesShowOnEveryLoadedPage() = runTest {
        val chat = FakeChat(30)
        val pager = startPager(chat)
        pager.loadOlder()
        for (number in 30 until 37) chat.set(number, "new")
        for (number in listOf(15, 24, 25, 36)) {
            chat.set(number, "edited")
            assertEquals("edited", loaded.messages.first { it.id == "$number" }.text)
        }
        assertEquals((15 until 37).toList(), numbers)
    }

    @Test
    fun pageWithoutReadableMessagesStillCounts() = runTest {
        val chat = FakeChat(30).apply { unreadable = (15 until 25).toSet() }
        val pager = startPager(chat)
        pager.loadOlder()
        assertEquals((25 until 30).toList(), numbers)
        assertEquals(1, loaded.olderPageCount)
        assertTrue(loaded.hasOlder)
        pager.loadOlder()
        assertEquals((5 until 15) + (25 until 30), numbers)
    }

    @Test
    fun oldLocalCopyIsReplacedByTheNewestMessages() = runTest {
        val chat = FakeChat(100)
        chat.isOffline = true
        chat.localNumbers = (0 until 20).toSet()
        startPager(chat)
        assertEquals((15 until 20).toList(), numbers)
        chat.confirm()
        assertEquals((95 until 100).toList(), numbers)
    }

    @Test
    fun reconnectingAfterReadingOfflineLeavesNoGap() = runTest {
        val chat = FakeChat(60)
        chat.isOffline = true
        chat.localNumbers = ((0 until 10) + (20 until 40)).toSet()
        val pager = startPager(chat)
        pager.loadOlder()
        pager.loadOlder()
        assertEquals((5 until 10) + (20 until 40), numbers)
        chat.confirm()
        assertEquals((numbers.first() until 60).toList(), numbers)
        assertTrue(loaded.hasOlder)
    }

    @Test
    fun olderPageWaitsForTheServerThenUsesTheLocalCopy() = runTest {
        val chat = FakeChat(30)
        val pager = startPager(chat)
        chat.isOffline = true
        pager.loadOlder()
        advanceTimeBy(2_999)
        assertEquals((25 until 30).toList(), numbers)
        // Still loading: asking again doesn't start another page.
        pager.loadOlder()
        assertEquals(2, chat.ranges.size)
        advanceTimeBy(1)
        runCurrent()
        assertEquals((15 until 30).toList(), numbers)
    }

    @Test
    fun stoppingRemovesEveryListener() = runTest {
        val chat = FakeChat(30)
        val pager = startPager(chat)
        pager.loadOlder()
        pager.stop()
        assertTrue(chat.ranges.isEmpty())
        pager.loadOlder()
        assertTrue(chat.ranges.isEmpty())
    }

    @Test
    fun loadsOlderOnlyNearTheTopAfterScrollingUp() {
        // Just opened, at the bottom.
        assertFalse(MessagePager.shouldLoadOlder(rowsAbove = 15, visibleRows = 10, isScrolledUp = false))
        assertFalse(MessagePager.shouldLoadOlder(rowsAbove = 20, visibleRows = 10, isScrolledUp = true))
        assertTrue(MessagePager.shouldLoadOlder(rowsAbove = 19, visibleRows = 10, isScrolledUp = true))
        // The messages don't fill the screen.
        assertTrue(MessagePager.shouldLoadOlder(rowsAbove = 0, visibleRows = 6, isScrolledUp = false))
        // Not laid out yet.
        assertFalse(MessagePager.shouldLoadOlder(rowsAbove = 0, visibleRows = 0, isScrolledUp = false))
    }
}
