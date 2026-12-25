package com.ktw.circumvent

import com.google.firebase.Timestamp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.ui.ChatSurpriseWatch
import com.ktw.circumvent.util.ChatSurprise
import com.ktw.circumvent.util.MessageCursor
import com.ktw.circumvent.util.MessagePageSnapshot
import com.ktw.circumvent.util.MessageRange
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

private const val SENTENCE = "Please bring a blue umbrella to the picnic! #picnic2026"
private const val SENTENCE_HASH: ULong = 6_286_961_137_441_656_010u
private const val HOUR = 3_600L

/** Tuesday, January 12, 2027, 2 PM Mountain time. */
private const val SENT = 1_799_787_600L

/** Stands in for Firestore: listeners on everything from a second on. */
private class FakeSurpriseChat {
    private var messages = listOf<Message>()

    /** Answer from the local copy only, until [confirm]. */
    var isOffline = false

    /** What the local copy misses while offline. */
    var missingIds: Set<String> = emptySet()

    /** Every range that was ever listened to. */
    val ranges = mutableListOf<MessageRange>()
    private val listeners = sortedMapOf<Int, Pair<MessageRange, (MessagePageSnapshot) -> Unit>>()
    val listenerCount: Int get() = listeners.size

    fun listen(range: MessageRange, onChange: (MessagePageSnapshot) -> Unit): () -> Unit {
        ranges += range
        val id = ranges.size
        listeners[id] = range to onChange
        send(id)
        return { listeners.remove(id) }
    }

    fun add(id: String, at: Long, text: String? = SENTENCE) {
        messages = (messages + Message(id, "c", "ann", MessageType.TEXT, text, createdAtEpochMs = at * 1_000))
            .sortedBy { it.createdAtEpochMs }
        sendAll()
    }

    fun change(id: String, change: (Message) -> Message) {
        messages = messages.map { if (it.id == id) change(it) else it }
        sendAll()
    }

    fun confirm() {
        isOffline = false
        sendAll()
    }

    fun sendAll() = listeners.keys.toList().forEach(::send)

    private fun send(id: Int) {
        val (range, onChange) = listeners[id] ?: return
        val from = (range as MessageRange.From).start.createdAt.seconds
        val known = messages.filter { it.createdAtEpochMs >= from * 1_000 && !(isOffline && it.id in missingIds) }
        onChange(MessagePageSnapshot(known, known.size, oldest = null, isFromCache = isOffline))
    }
}

class ChatSurpriseWatchTest {
    private val chat = FakeSurpriseChat()

    /** Every answer the watch gave. */
    private val answers = mutableListOf<List<String>>()
    private val starts: List<String> get() = answers.lastOrNull().orEmpty()
    private val watch = ChatSurpriseWatch(SENTENCE_HASH, chat::listen) { found -> answers += found.map { it.messageId } }

    private fun open(at: Long) = watch.start(at * 1_000)

    private fun from(time: Long) = MessageRange.From(MessageCursor("0", Timestamp(time, 0)))

    @Test
    fun findsAStartFarBeforeTheLoadedMessages() {
        chat.add("start", SENT)
        repeat(300) { chat.add("m$it", SENT + 60 + it * 700L, "Hello") }
        open(SENT + 71 * HOUR)
        assertEquals(listOf("start"), starts)
    }

    @Test
    fun listensOnceWhenThereIsNoSentence() {
        chat.add("old", SENT - 300 * HOUR)
        chat.add("m", SENT - 60, "Hello")
        open(SENT)
        assertEquals(listOf<MessageRange>(from(SENT - 109 * HOUR)), chat.ranges)
        assertEquals(emptyList<List<String>>(), answers)
    }

    @Test
    fun looksFurtherBackForAnEarlierStart() {
        chat.add("older", SENT - 160 * HOUR)
        chat.add("newer", SENT - 100 * HOUR)
        chat.isOffline = true
        open(SENT)
        assertEquals(emptyList<List<String>>(), answers)
        chat.confirm()
        assertEquals(
            listOf<MessageRange>(from(SENT - 109 * HOUR), from(SENT - 209 * HOUR), from(SENT - 269 * HOUR)),
            chat.ranges,
        )
        // The newer one was sent while the older one ran, and was never given out.
        assertEquals(listOf(listOf("older")), answers)
        assertEquals(1, chat.listenerCount)
    }

    @Test
    fun waitsForTheServer() {
        chat.add("first", SENT)
        chat.add("second", SENT + HOUR)
        chat.isOffline = true
        chat.missingIds = setOf("first")
        open(SENT + 71 * HOUR)
        assertEquals(emptyList<List<String>>(), answers)
        chat.confirm()
        assertEquals(listOf(listOf("first")), answers)
    }

    @Test
    fun deletingOrEditingTheStartEndsIt() {
        chat.add("first", SENT)
        chat.add("second", SENT + HOUR)
        open(SENT + 71 * HOUR)
        assertEquals(listOf("first"), starts)
        chat.change("first") { it.copy(isDeleted = true, text = null) }
        assertEquals(listOf("second"), starts)
        chat.change("second") { it.copy(isEdited = true) }
        assertEquals(emptyList<String>(), starts)
    }

    @Test
    fun findsAStartWhoseTextArrivesLate() {
        chat.add("start", SENT, text = null)
        open(SENT + 71 * HOUR)
        assertEquals(emptyList<String>(), starts)
        chat.change("start") { it.copy(text = SENTENCE) }
        assertEquals(listOf("start"), starts)
    }

    @Test
    fun aMessageThatIsStillBeingSentDoesNotCount() {
        open(SENT)
        chat.isOffline = true
        chat.add("start", SENT + 5, text = null)
        chat.change("start") { it.copy(text = SENTENCE, isSending = true) }
        assertEquals(emptyList<String>(), starts)
        chat.change("start") { it.copy(isSending = false) }
        assertEquals(listOf("start"), starts)
    }

    @Test
    fun theStartStaysWhenTheConnectionDrops() {
        chat.add("start", SENT)
        open(SENT + 71 * HOUR)
        chat.isOffline = true
        chat.sendAll()
        // The same answer isn't given twice either.
        assertEquals(listOf(listOf("start")), answers)
    }

    @Test
    fun linesComeWithTheClockAndGoAtTheEnd() {
        chat.add("start", SENT)
        open(SENT + 60)
        val start = ChatSurprise.Start("start", SENT)
        val members = listOf("ann", "ben", "cat")
        fun count(now: Long) = ChatSurprise.shownLines(listOf(start), members, now).size
        assertEquals(listOf("start"), starts)
        ChatSurprise.lines(start, members).forEachIndexed { number, line ->
            assertEquals(number, count(line.time - 1))
            assertEquals(number + 1, count(line.time))
        }
        assertEquals(18, count(ChatSurprise.goneAt(start) - 1))
        assertEquals(0, count(ChatSurprise.goneAt(start)))
    }

    @Test
    fun stoppingEndsTheListener() {
        chat.add("start", SENT)
        open(SENT + 71 * HOUR)
        val reads = chat.ranges.size
        assertNotEquals(0, chat.listenerCount)
        open(SENT + 71 * HOUR)
        assertEquals(reads, chat.ranges.size)
        watch.stop()
        assertEquals(0, chat.listenerCount)
    }
}
