package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.ServerErrors
import com.ktw.circumvent.util.DirectoryPerson
import com.ktw.circumvent.util.MemberSearch
import com.ktw.circumvent.util.MemberSearchState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class MemberSearchTest {
    private val ann = DirectoryPerson("a", "Ann", "#2E6150")

    @Test
    fun searchNeedsTwoLettersAndSendsAtMostForty() {
        assertNull(MemberSearch.searchableQuery(" a "))
        assertEquals("an", MemberSearch.searchableQuery(" an "))
        assertEquals("a".repeat(40), MemberSearch.searchableQuery("a".repeat(50)))
        assertNull("one emoji is one character", MemberSearch.searchableQuery("😀"))
        assertEquals("😀".repeat(40), MemberSearch.searchableQuery("😀".repeat(41)))
    }

    @Test
    fun peopleStayWhileTypingOnAndClearWhenTooShort() {
        val found = MemberSearchState().typing("an").searching().found("an", listOf(ann))
        assertEquals(listOf(ann), found.results)
        assertFalse(found.isSearching)
        assertEquals(listOf(ann), found.typing("ann").searching().results)
        assertEquals(MemberSearchState(query = "a"), found.typing("a"))
    }

    @Test
    fun anOldAnswerIsIgnored() {
        val state = MemberSearchState().typing("bob").searching()
        assertEquals(state, state.found("an", listOf(ann)))
        assertEquals(state, state.failed("an", "Failed"))
        assertEquals("closed and reopened", MemberSearchState(), MemberSearchState().found("an", listOf(ann)))
    }

    @Test
    fun noResultsAndErrorsAreShown() {
        val state = MemberSearchState().typing("zed ").searching()
        assertEquals("No one on Yak Yak matches “zed”.", state.found("zed", emptyList()).status)
        val failed = state.copy(results = listOf(ann)).failed("zed", "Failed")
        assertEquals("Failed", failed.error)
        assertTrue(failed.results.isEmpty())
        assertNull(failed.searching().error)
    }

    @Test
    fun searchErrorsMatchTheIPhone() {
        assertEquals(
            "Too many searches. Wait a minute and try again.",
            ServerErrors.searchText("RESOURCE_EXHAUSTED", "raw"),
        )
        assertEquals("Name search isn't available yet.", ServerErrors.searchText("NOT_FOUND", "NOT_FOUND"))
        assertEquals(ServerErrors.UNREACHABLE, ServerErrors.searchText("UNAVAILABLE", "UNAVAILABLE"))
        assertEquals("Search failed. Try again.", ServerErrors.searchText("INTERNAL", "INTERNAL"))
    }

    @Test
    fun noConnectionIsRecognizedByItsCause() {
        val offline = RuntimeException("INTERNAL", IOException("Unable to resolve host"))
        assertEquals(ServerErrors.UNREACHABLE, ServerErrors.searchText(offline))
        assertEquals(ServerErrors.UNREACHABLE, ServerErrors.text(offline, "Fallback"))
        assertEquals("Search failed. Try again.", ServerErrors.searchText(IllegalStateException("raw")))
    }

    @Test
    fun readsThePeopleInAResponse() {
        val response = mapOf(
            "results" to listOf(
                mapOf("uid" to "a", "displayName" to "Ann", "avatarColor" to "#2E6150"),
                mapOf("uid" to "b", "displayName" to "Bob", "avatarColor" to "#2F5D8C", "photoURL" to "https://x/b.jpg"),
                mapOf("uid" to "nameless"),
            ),
        )
        assertEquals(
            listOf(ann, DirectoryPerson("b", "Bob", "#2F5D8C", "https://x/b.jpg")),
            FirestoreMapper.directoryPeople(response),
        )
        assertTrue(FirestoreMapper.directoryPeople(null).isEmpty())
    }
}
