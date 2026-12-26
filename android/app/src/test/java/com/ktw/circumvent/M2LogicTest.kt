package com.ktw.circumvent

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.util.NotificationRouting
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.TapbackLogic
import com.ktw.circumvent.util.TypingPresence
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class M2LogicTest {
    @Test
    fun typingExpiryAndCopy() {
        val now = 100_000L
        val typingAt = mapOf(
            "brenda" to now - 2_000L,
            "logan" to now - 9_000L,
            "me" to now,
        )
        assertEquals(listOf("brenda"), TypingPresence.activeTypistIds(typingAt, "me", now))
        assertEquals("Brenda is typing…", TypingPresence.indicatorText(listOf("Brenda")))
        assertEquals("2 people are typing…", TypingPresence.indicatorText(listOf("Brenda", "Logan")))
        assertTrue(TypingPresence.shouldPublish(null, now))
        assertFalse(TypingPresence.shouldPublish(now - 1_000L, now))
        assertFalse(TypingPresence.shouldPublish(now - 4_900L, now))
        assertTrue(TypingPresence.shouldPublish(now - 5_000L, now))
    }

    @Test
    fun unreadAndReadReceiptCopy() {
        val lastAt = 50L
        var chat = Chat(
            id = "alice_bob",
            memberIds = listOf("alice", "bob"),
            createdBy = "alice",
            createdAtEpochMs = 1L,
            updatedAtEpochMs = lastAt,
            lastMessageText = "Hi",
            lastMessageSenderId = "bob",
            lastMessageAtEpochMs = lastAt,
        )
        assertTrue(ReadReceiptLogic.isUnread(chat, "alice"))
        chat = chat.copy(lastReadAtEpochMs = mapOf("alice" to lastAt))
        assertFalse(ReadReceiptLogic.isUnread(chat, "alice"))
        assertFalse(ReadReceiptLogic.isUnread(chat, "bob"))

        val outgoing = Message(
            id = "m1",
            chatId = chat.id,
            senderId = "alice",
            type = MessageType.TEXT,
            text = "Hello",
            createdAtEpochMs = 40L,
        )
        chat = chat.copy(
            lastMessageSenderId = "alice",
            lastReadAtEpochMs = mapOf("bob" to 41L),
        )
        assertEquals(
            "Read",
            ReadReceiptLogic.statusText(outgoing, listOf(outgoing), chat, "alice", mapOf("bob" to "Bob")),
        )

        chat = chat.copy(
            isGroup = true,
            memberIds = listOf("alice", "bob", "cara"),
            lastReadAtEpochMs = mapOf("bob" to 41L, "cara" to 42L),
        )
        assertEquals(
            "Read by Brenda, Logan",
            ReadReceiptLogic.statusText(
                outgoing,
                listOf(outgoing),
                chat,
                "alice",
                mapOf("bob" to "Brenda", "cara" to "Logan"),
            ),
        )
    }

    @Test
    fun voiceMessagesAreSeenAndPlayedButNeverRead() {
        val voice = Message(
            id = "v1",
            chatId = "chat",
            senderId = "alice",
            type = MessageType.AUDIO,
            mediaPath = "v1.m4a",
            createdAtEpochMs = 40L,
        )
        val single = Chat(
            id = "chat",
            memberIds = listOf("alice", "bob"),
            createdBy = "alice",
            createdAtEpochMs = 1L,
            updatedAtEpochMs = 40L,
        )
        val group = single.copy(isGroup = true, memberIds = listOf("alice", "bob", "cara"))
        val names = mapOf("bob" to "Brenda", "cara" to "Belle", "gone" to "Gone")
        fun text(chat: Chat, message: Message = voice, readBy: List<String> = emptyList(), names: Map<String, String>) =
            ReadReceiptLogic.statusText(
                message, listOf(message), chat.copy(lastReadAtEpochMs = readBy.associateWith { 50L }), "alice", names,
            )
        fun playedBy(vararg uids: String) = voice.copy(playedAtEpochMs = uids.associateWith { 60L })

        assertEquals("Delivered", text(single, names = names))
        assertEquals("Seen", text(single, readBy = listOf("bob"), names = names))
        assertEquals("Played", text(single, playedBy("bob"), listOf("bob"), names))
        // The read marker isn't here yet.
        assertEquals("Played", text(single, playedBy("bob"), names = names))

        val both = listOf("bob", "cara")
        assertEquals("Seen by Brenda, Belle", text(group, readBy = both, names = names))
        assertEquals("Played by Belle", text(group, playedBy("cara"), both, names))
        assertEquals("Played by Brenda, Belle", text(group, playedBy("cara", "bob"), both, names))
        assertEquals("Played", text(group, playedBy("bob"), both, emptyMap()))
        // Someone who left the group, and the sender, don't count.
        assertEquals("Seen by Brenda", text(group, playedBy("gone", "alice"), listOf("bob"), names))
        assertEquals("Sending…", text(group, playedBy("bob").copy(isSending = true), both, names))
    }

    @Test
    fun playsCountAsAChangeOnlyWhereTheyShow() {
        fun voice(id: String, sender: String, at: Long) = Message(
            id = id,
            chatId = "chat",
            senderId = sender,
            type = MessageType.AUDIO,
            mediaPath = "$id.m4a",
            createdAtEpochMs = at,
        )
        val before = listOf(voice("old", "alice", 1), voice("latest", "alice", 2), voice("theirs", "bob", 3))
        val after = before.map { it.copy(playedAtEpochMs = mapOf("cara" to 9L)) }
        val shown = ReadReceiptLogic.withVisiblePlays(after, "alice")
        assertEquals(listOf(before[0], after[1], before[2]), shown)
        assertEquals(before, ReadReceiptLogic.withVisiblePlays(before, "alice"))
    }

    @Test
    fun backButtonCountsOtherUnreadChats() {
        fun chat(id: String, readAt: Long? = null, sender: String = "bob", muted: Boolean = false) = Chat(
            id = id,
            memberIds = listOf("alice", "bob"),
            createdBy = "alice",
            createdAtEpochMs = 1L,
            updatedAtEpochMs = 50L,
            lastMessageText = "Hi",
            lastMessageSenderId = sender,
            lastMessageAtEpochMs = 50L,
            lastReadAtEpochMs = readAt?.let { mapOf("alice" to it) }.orEmpty(),
            mutedBy = if (muted) mapOf("alice" to true) else emptyMap(),
        )
        val chats = listOf(
            chat("new"),
            chat("old", readAt = 40L),
            chat("read", readAt = 60L),
            chat("mine", sender = "alice"),
            chat("muted", muted = true),
        )
        fun others(openChatId: String) = ReadReceiptLogic.otherUnreadCount(chats, openChatId, "alice")
        assertEquals(1, others("old"))
        assertEquals(2, others("read"))
        assertEquals(2, others("muted"))
        assertEquals(0, ReadReceiptLogic.otherUnreadCount(chats.take(1), "new", "alice"))

        assertEquals("Back", ReadReceiptLogic.backButtonLabel(0))
        assertEquals("Back, 1 other chat with unread messages", ReadReceiptLogic.backButtonLabel(1))
        assertEquals("Back, 2 other chats with unread messages", ReadReceiptLogic.backButtonLabel(2))
    }

    @Test
    fun sendingStatusUntilTheServerHasTheMessage() {
        val chat = Chat(
            id = "alice_bob",
            memberIds = listOf("alice", "bob"),
            createdBy = "alice",
            createdAtEpochMs = 1L,
            updatedAtEpochMs = 40L,
        )
        fun message(id: String, at: Long, sending: Boolean) = Message(
            id = id,
            chatId = chat.id,
            senderId = "alice",
            type = MessageType.TEXT,
            text = id,
            createdAtEpochMs = at,
            isSending = sending,
        )
        fun texts(messages: List<Message>, chat: Chat) =
            messages.map { ReadReceiptLogic.statusText(it, messages, chat, "alice", emptyMap()) }

        val first = message("m1", 40L, sending = false)
        val offline = listOf(first, message("m2", 50L, sending = true), message("m3", 60L, sending = true))
        // Every unsent message says so; the last one the server has keeps its own status.
        assertEquals(listOf("Delivered", "Sending…", "Sending…"), texts(offline, chat))
        // This phone's clock may be behind the reader's: an unsent message is never "Read".
        val readLater = chat.copy(lastReadAtEpochMs = mapOf("bob" to 70L))
        assertEquals(listOf("Read", "Sending…", "Sending…"), texts(offline, readLater))

        val sent = offline.map { it.copy(isSending = false) }
        assertEquals(listOf(null, null, "Delivered"), texts(sent, chat))
    }

    @Test
    fun tapbackToggleAndAggregation() {
        assertEquals(Tapback.HEART, TapbackLogic.toggled(null, Tapback.HEART))
        assertNull(TapbackLogic.toggled(Tapback.HEART, Tapback.HEART))
        assertEquals(Tapback.LAUGH, TapbackLogic.toggled(Tapback.HEART, Tapback.LAUGH))

        val reacted = TapbackLogic.applying(emptyMap(), "bob", Tapback.HEART)
        assertEquals(Tapback.HEART, reacted["bob"])
        val switched = TapbackLogic.applying(reacted, "bob", Tapback.LAUGH)
        assertEquals(Tapback.LAUGH, switched["bob"])
        val cleared = TapbackLogic.applying(switched, "bob", Tapback.LAUGH)
        assertNull(cleared["bob"])

        val aggregates = TapbackLogic.aggregates(
            mapOf("bob" to Tapback.HEART, "cara" to Tapback.HEART, "alice" to Tapback.LAUGH),
            "alice",
        )
        assertEquals(listOf(Tapback.HEART, Tapback.LAUGH), aggregates.map { it.tapback })
        assertEquals(2, aggregates.first().count)
        assertTrue(aggregates.last().includesCurrentUser)
        assertEquals(Tapback.HEART, Tapback.fromWire("❤️"))
    }

    @Test
    fun notificationDeepLinkRouting() {
        assertEquals("alice_bob", NotificationRouting.chatIdFrom(mapOf("chatId" to "alice_bob")))
        assertEquals("group-1", NotificationRouting.chatIdFromIntentExtras(null, "group-1"))
        assertTrue(NotificationRouting.shouldSuppressForegroundBanner("c1", "c1"))
        assertFalse(NotificationRouting.shouldSuppressForegroundBanner("c1", "c2"))
        assertFalse(NotificationRouting.shouldSuppressForegroundBanner(null, "c1"))
    }

    @Test
    fun quickReactionsShowTheMostUsedFirst() {
        fun emoji(value: String) = requireNotNull(Tapback.fromWire(value))
        assertEquals(Tapback.quickPicks, TapbackLogic.quickPicks(emptyMap()))
        // The defaults fill the row, without repeating what is already there.
        assertEquals(
            listOf("🔥", "❤️", "🎉", "👍", "😂", "👎", "😮", "😢", "🙏"),
            TapbackLogic.quickPicks(
                mapOf(Tapback.PARTY to 2, emoji("🔥") to 5, Tapback.HEART to 2, emoji("✅") to 0),
            ).map { it.emoji },
        )

        // More different ones than there are spots: the least used are left out.
        val animals = listOf("🐶", "🐱", "🐭", "🐹", "🐰", "🦊", "🐻", "🐼", "🐨", "🐯").map(::emoji)
        val counts = animals.withIndex().associate { (index, animal) -> animal to 20 - index }
        assertEquals(animals.take(9), TapbackLogic.quickPicks(counts))
        // The user's own reaction is still offered, so it can be removed.
        assertEquals(animals.take(9) + Tapback.HEART, TapbackLogic.menuChoices(Tapback.HEART, counts))
        assertEquals(animals.take(9), TapbackLogic.menuChoices(animals[0], counts))
        assertEquals(animals.take(9), TapbackLogic.menuChoices(null, counts))
    }

    @Test
    fun notificationTitleFallsBackToAppName() {
        assertEquals("Family", NotificationRouting.title("Family", "Other"))
        assertEquals("Family", NotificationRouting.title(null, "Family"))
        assertEquals("Family", NotificationRouting.title(" ", "Family"))
        assertEquals("Yak Yak", NotificationRouting.title(null, null))
        assertEquals("Yak Yak", NotificationRouting.title("", " "))
    }
}
