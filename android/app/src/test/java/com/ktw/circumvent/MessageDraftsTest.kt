package com.ktw.circumvent

import com.ktw.circumvent.data.DraftStorage
import com.ktw.circumvent.data.MessageDrafts
import com.ktw.circumvent.util.FormatChange
import com.ktw.circumvent.util.FormattedText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageDraftsTest {
    private class MemoryStorage : DraftStorage {
        val entries = mutableMapOf<String, String>()

        override fun keys() = entries.keys.toSet()
        override fun get(key: String) = entries[key]
        override fun set(key: String, value: String?) {
            if (value == null) entries.remove(key) else entries[key] = value
        }
    }

    private val storage = MemoryStorage()

    /** As after the app was closed and opened again. */
    private fun reopened(uid: String? = "alice") = MessageDrafts(storage).apply { keepOnly(uid) }

    private fun plain(text: String) = FormattedText.plain(text)

    @Test
    fun eachChatKeepsItsDraft() {
        val drafts = reopened()
        drafts.open("alice", "c1").save(plain("Running late, \"save\" me\na seat 🎂 "))
        drafts.open("alice", "c2").save(plain("Happy birthday"))
        assertEquals("Running late, \"save\" me\na seat 🎂 ", drafts.open("alice", "c1").text.text)
        assertEquals("Happy birthday", reopened().open("alice", "c2").text.text)
        assertEquals("", reopened().open("alice", "c3").text.text)
    }

    @Test
    fun formattingIsKept() {
        val formatted = plain("Dinner at five").changingCharacters(10, 14, FormatChange.bold(true))
        reopened().open("alice", "c1").save(formatted)
        assertTrue(reopened().open("alice", "c1").text.looksLike(formatted))
    }

    @Test
    fun sentOrErasedDraftIsGone() {
        val draft = reopened().open("alice", "c1")
        draft.save(plain("Hello"))
        draft.save(plain(""))
        assertTrue(storage.entries.isEmpty())
        draft.save(plain("Hello"))
        draft.save(plain(" \n"))
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun closingAnOldScreenKeepsTheNewerDraft() {
        val drafts = reopened()
        val old = drafts.open("alice", "c1")
        old.save(plain("Hello"))
        drafts.open("alice", "c1").save(plain("Hello there"))
        old.save(plain("Hello"))
        assertEquals("Hello there", drafts.open("alice", "c1").text.text)
    }

    @Test
    fun signingOutErasesDrafts() {
        val drafts = reopened()
        val open = drafts.open("alice", "c1")
        open.save(plain("Hello"))
        drafts.keepOnly("alice")
        assertEquals("Hello", drafts.open("alice", "c1").text.text)

        drafts.keepOnly(null)
        assertTrue(storage.entries.isEmpty())
        // The chat's screen closes after the sign out.
        open.save(plain("Hello again"))
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun anotherPersonNeverSeesThem() {
        reopened().open("alice", "c1").save(plain("Hello"))
        val drafts = reopened("bob")
        assertEquals("", drafts.open("bob", "c1").text.text)
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun unreadableEntryIsNoDraft() {
        storage.entries["alice/c1"] = "{"
        assertEquals("", reopened().open("alice", "c1").text.text)
    }
}
