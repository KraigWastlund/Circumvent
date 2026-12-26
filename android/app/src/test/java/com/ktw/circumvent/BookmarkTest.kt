package com.ktw.circumvent

import com.google.firebase.Timestamp
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Bookmark
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.ui.BookmarkContent
import com.ktw.circumvent.ui.BookmarkJump
import com.ktw.circumvent.ui.SessionState
import com.ktw.circumvent.ui.ThreadBookmarks
import com.ktw.circumvent.ui.ThreadState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class BookmarkTest {
    private fun message(id: String) =
        Message(id = id, chatId = "c1", senderId = "bob", type = MessageType.TEXT, text = "Hi", createdAtEpochMs = 1)

    @Test
    fun readsABookmarkAndSkipsBrokenOnes() {
        val createdAt = Timestamp(5, 0)
        assertEquals(
            Bookmark("m1", "c1", 5_000),
            FirestoreMapper.bookmark("m1", mapOf("chatId" to "c1", "createdAt" to createdAt)),
        )
        assertNull(FirestoreMapper.bookmark("m1", mapOf("createdAt" to createdAt)))
        assertNull(FirestoreMapper.bookmark("m1", mapOf("chatId" to "", "createdAt" to createdAt)))
        assertNull(FirestoreMapper.bookmark("m1", mapOf("chatId" to "c1")))
    }

    @Test
    fun knowsWhichMessagesAreBookmarked() {
        assertEquals(emptySet<String>(), SessionState().bookmarkedIds)
        val session = SessionState(bookmarks = listOf(Bookmark("m2", "c1", 2), Bookmark("m1", "c2", 1)))
        assertEquals(setOf("m1", "m2"), session.bookmarkedIds)
        assertEquals(emptySet<String>(), session.copy(bookmarks = emptyList()).bookmarkedIds)
    }

    @Test
    fun theMenuAddsOrRemoves() {
        val calls = mutableListOf<String>()
        val bookmarks = ThreadBookmarks(
            ids = setOf("m1"),
            onAdd = { calls += "add ${it.id}" },
            onRemove = { calls += "remove $it" },
            opening = null,
            onOpened = {},
        )
        bookmarks.toggle(message("m1"))
        bookmarks.toggle(message("m2"))
        assertEquals(listOf("remove m1", "add m2"), calls)
    }

    @Test
    fun keepsLoadingUntilTheMessageOrTheStartOfTheChat() {
        val state = ThreadState(messages = listOf(message("m5"), message("m6")), hasOlderMessages = true)
        assertEquals(true, BookmarkJump.isLoaded("m5", state))
        assertEquals(false, BookmarkJump.isLoaded("m1", state))
        assertNull(BookmarkJump.isLoaded("m1", state.copy(hasOlderMessages = false)))
    }

    @Test
    fun aDeletedMessageCannotBeOpened() {
        assertEquals(BookmarkContent.Loaded(message("m1")), BookmarkContent.of(message("m1")))
        val gone = BookmarkContent.Gone("Message deleted")
        assertEquals(gone, BookmarkContent.of(message("m1").copy(isDeleted = true)))
        assertEquals(gone, BookmarkContent.of(null))
    }
}
