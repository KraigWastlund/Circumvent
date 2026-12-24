package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.LocalListReadings
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.SharedList
import com.ktw.circumvent.model.SharedListItem
import com.ktw.circumvent.model.SharedListLink
import com.ktw.circumvent.util.MessageDeletion
import com.ktw.circumvent.util.MessageEditing
import com.ktw.circumvent.util.ModerationLogic
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SharedListTest {
    private val line = mapOf(
        "senderId" to "system",
        "type" to "listChange",
        "text" to "Brenda added Milk to Groceries",
        "listId" to "l1",
        "listTitle" to "Groceries",
        "actorId" to "brenda",
        "createdAt" to 1_000L,
    )

    private fun message(data: Map<String, *>): Message = FirestoreMapper.message("listChange_e1", "g1", data)!!

    @Test
    fun mapsListLines() {
        val message = message(line)
        assertTrue(message.type.isSystem)
        assertEquals(SharedListLink("l1", "Groceries"), message.list)
        assertEquals("Brenda added Milk to Groceries", MessageHelpers.previewText(message))
        assertEquals("A list was updated", MessageHelpers.previewText(message(line - "text")))
    }

    @Test
    fun aDeletedListHasNothingToOpen() {
        assertNull(message(line - "listId" - "listTitle").list)
        assertNull(message(line + ("listId" to "")).list)
    }

    @Test
    fun nobodyCanMakeTheirOwnMessageOpenAList() {
        assertNull(message(line + ("type" to "text") + ("senderId" to "brenda")).list)
    }

    @Test
    fun listLinesHaveNoActions() {
        val message = message(line)
        assertFalse(MessageDeletion.canDelete(message, "brenda"))
        assertFalse(MessageEditing.canEdit(message, "brenda"))
        assertFalse(ModerationLogic.canReport(message, "kraig"))
        assertNull(MessageHelpers.copyableText(message))
    }

    @Test
    fun mapsListsAndItems() {
        assertEquals(
            SharedList("l1", "Groceries", 5L),
            FirestoreMapper.sharedList("l1", mapOf("title" to "Groceries", "createdBy" to "kraig", "createdAt" to 5L)),
        )
        assertNull(FirestoreMapper.sharedList("l1", mapOf("title" to "Groceries")))
        val open = mapOf("text" to "Milk", "addedBy" to "kraig", "createdAt" to 5L, "done" to false)
        assertEquals(SharedListItem("i1", "Milk", 5L), FirestoreMapper.sharedListItem("i1", open))
        assertEquals(
            SharedListItem("i1", "Milk", 5L, isDone = true, doneBy = "brenda", doneAtEpochMs = 9L),
            FirestoreMapper.sharedListItem("i1", open + mapOf("done" to true, "doneBy" to "brenda", "doneAt" to 9L)),
        )
        assertNull(FirestoreMapper.sharedListItem("i1", open - "text"))
    }

    @Test
    fun newestListsComeFirst() {
        val lists = listOf(SharedList("a", "A", 1), SharedList("b", "B", 3), SharedList("c", "C", 3))
        assertEquals(listOf("c", "b", "a"), SharedList.newestFirst(lists).map { it.id })
    }

    @Test
    fun checkedItemsGoBelowTheRest() {
        val items = listOf(
            SharedListItem("oldest", "", 1),
            SharedListItem("doneFirst", "", 9, isDone = true, doneBy = "k", doneAtEpochMs = 10),
            SharedListItem("newest", "", 5),
            SharedListItem("doneLast", "", 2, isDone = true, doneBy = "k", doneAtEpochMs = 20),
        )
        assertEquals(
            listOf("newest", "oldest", "doneLast", "doneFirst"),
            SharedListItem.displayOrder(items).map { it.id },
        )
    }

    @Test
    fun entriesAreTrimmedAndCut() {
        assertEquals("Milk", SharedList.entry("  Milk \n", 80))
        assertNull(SharedList.entry("  \n", 80))
        assertEquals("abc", SharedList.entry("abcdef", 3))
        // An emoji that doesn't fit is left out whole.
        assertEquals("ab", SharedList.entry("ab\uD83E\uDD5B", 3))
        assertEquals("ab\uD83E\uDD5B", SharedList.entry("ab\uD83E\uDD5B", 4))
    }

    @Test
    fun emptyOfflineIsUnknownUntilSomethingWasThere() {
        val fresh = LocalListReadings<String>()
        assertEquals(Reading.Unresolved, fresh.next(emptyList(), fromCache = true))
        assertEquals(Reading.Value(emptyList<String>(), false), fresh.next(emptyList(), fromCache = false))

        // The last item removed without a connection.
        val offline = LocalListReadings<String>()
        offline.next(listOf("Milk"), fromCache = true)
        assertEquals(Reading.Value(emptyList<String>(), true), offline.next(emptyList(), fromCache = true))
    }
}
