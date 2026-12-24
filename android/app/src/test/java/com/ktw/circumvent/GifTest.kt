package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.GifSearchException
import com.ktw.circumvent.data.GifSource
import com.ktw.circumvent.data.KlipyClient
import com.ktw.circumvent.model.GifAttachment
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.ui.GifPicker
import com.ktw.circumvent.util.GifMessage
import com.ktw.circumvent.util.GifPage
import com.ktw.circumvent.util.GifResult
import com.ktw.circumvent.util.KlipyResponse
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.json.JSONException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class GifTest {
    private val gifUrl = "https://static.klipy.com/ii/935d/14/af/um0L4dFH.gif"

    private fun message(gif: Any?, extra: Map<String, Any> = emptyMap()): Message = FirestoreMapper.message(
        "m",
        "c",
        mapOf("senderId" to "a", "type" to "text", "text" to "GIF", "createdAt" to 1L, "gif" to gif) + extra,
    )!!

    @Test
    fun mapsGifAndRoundTrips() {
        val gif = GifAttachment(gifUrl, 498, 280, "Hello")
        val mapped = message(GifMessage.fields(gif))
        assertEquals(gif, mapped.gif)
        assertEquals("GIF", MessageHelpers.previewText(mapped))
        // Firestore returns whole numbers as Long.
        assertEquals(498, message(mapOf("url" to gifUrl, "width" to 498L, "height" to 280L)).gif?.width)
        assertFalse("title" in GifMessage.fields(gif.copy(title = null)))
        assertNull(message(GifMessage.fields(gif), mapOf("deleted" to true)).gif)
    }

    @Test
    fun badGifFallsBackToText() {
        val size = mapOf("width" to 1, "height" to 1)
        listOf(
            size + ("url" to "https://evil.example/a.gif"),
            size + ("url" to "http://static.klipy.com/a.gif"),
            size + ("url" to "https://static.klipy.com.evil.com/a.gif"),
            size + ("url" to "https://evil.com/x.klipy.com/a.gif"),
            size + ("url" to "https://a@static.klipy.com/a.gif"),
            size + ("url" to "$gifUrl\n"),
            size + ("url" to gifUrl + "a".repeat(1000)),
            mapOf("url" to gifUrl, "width" to 0, "height" to 1),
            mapOf("url" to gifUrl),
            "gif",
            null,
        ).forEach { bad ->
            assertNull("$bad", message(bad).gif)
            assertEquals("GIF", MessageHelpers.previewText(message(bad)))
        }
        assertTrue(GifMessage.isAllowedUrl("https://static1.klipy.com/a.gif?delivery=a%2Fb&x=1"))
    }

    @Test
    fun decodesKlipyPageAndSkipsUnusableEntries() {
        val page = KlipyResponse.decode(
            """
            {"result":true,"data":{"data":[
              {"id":8041071659142944,"slug":"hello","title":" Hello ","type":"gif","file":{
                "hd":{"gif":{"url":"https://static.klipy.com/hd.gif","width":498,"height":498,"size":4001918}},
                "md":{"gif":{"url":"https://static.klipy.com/md.gif","width":300,"height":300,"size":9}},
                "sm":{"gif":{"url":"https://static.klipy.com/sm.gif","width":100,"height":100,"size":9}},
                "xs":{"webp":{"url":"https://static.klipy.com/xs.webp","width":50,"height":50,"size":9}}}},
              {"type":"ad","content":"<html></html>","width":300,"height":50},
              {"id":2,"slug":"only-hd","title":null,"type":"gif","file":{
                "hd":{"gif":{"url":"https://static.klipy.com/b.gif","width":10,"height":20}}}},
              {"id":3,"slug":"elsewhere","title":"","type":"gif","file":{
                "hd":{"gif":{"url":"https://evil.example/b.gif","width":10,"height":20}}}}
            ],"current_page":1,"per_page":24,"has_next":true}}
            """,
        )
        assertTrue(page.hasNext)
        assertEquals(listOf("hello", "only-hd"), page.results.map { it.id })
        assertEquals("https://static.klipy.com/md.gif", page.results[0].full.url)
        assertEquals("https://static.klipy.com/sm.gif", page.results[0].preview.url)
        assertEquals("Hello", page.results[0].full.title)
        assertEquals("https://static.klipy.com/b.gif", page.results[1].preview.url)
        assertNull(page.results[1].full.title)
        assertThrows(JSONException::class.java) { KlipyResponse.decode("""{"result":false}""") }
    }

    /** Without the key there is no GIF in the + menu. */
    @Test
    fun appHasKlipyKey() {
        // Not assertNotNull on the key itself, so it can't end up in a test report.
        assertTrue(KlipyClient.shared != null)
    }

    @Test
    fun requestUrls() {
        assertEquals(
            "https://api.klipy.com/api/v1/KEY/gifs/trending?page=1&per_page=24&content_filter=high&format_filter=gif",
            KlipyClient.pageUrl("KEY", "  ", 1),
        )
        assertEquals(
            "https://api.klipy.com/api/v1/KEY/gifs/search?page=2&per_page=24&content_filter=high&format_filter=gif" +
                "&q=a%2Bb%20%26%20c",
            KlipyClient.pageUrl("KEY", " a+b & c ", 2),
        )
        assertEquals("https://api.klipy.com/api/v1/KEY/gifs/share/a%2Fb", KlipyClient.shareUrl("KEY", "a/b"))
    }

    private class FakeSource : GifSource {
        val requests = mutableListOf<Pair<String, Int>>()
        var failure: GifSearchException? = null
        var respond: (String, Int) -> GifPage = { query, page -> page("$query$page", hasNext = true) }

        override suspend fun page(query: String, page: Int): GifPage {
            requests += query to page
            delay(100)
            failure?.let { throw it }
            return respond(query, page)
        }

        override suspend fun reportShare(slug: String, query: String) = Unit
    }

    @Test
    fun pickerWaitsForAPauseInTyping() = runTest {
        val source = FakeSource()
        val picker = GifPicker(source, this)
        advanceUntilIdle()
        assertEquals(listOf("1"), picker.results.map { it.id })
        "cat".indices.forEach {
            picker.onSearchChanged("cat".substring(0, it + 1))
            advanceTimeBy(100)
        }
        // The old results stay while the new ones load.
        assertEquals(listOf("1"), picker.results.map { it.id })
        advanceUntilIdle()
        assertEquals(listOf("" to 1, "cat" to 1), source.requests)
        assertEquals(listOf("cat1"), picker.results.map { it.id })
        // Neither a space nor typing back to the same search asks KLIPY again.
        picker.onSearchChanged("cat ")
        picker.onSearchChanged("cats")
        picker.onSearchChanged("cat")
        advanceUntilIdle()
        assertEquals(2, source.requests.size)
        assertTrue(picker.canLoadMore)
    }

    @Test
    fun pickerKeepsOrderAndDropsRepeatsAcrossPages() = runTest {
        val source = FakeSource().apply {
            respond = { _, page -> if (page == 1) page("b", "a", hasNext = true) else page("a", "c", hasNext = false) }
        }
        val picker = GifPicker(source, this)
        advanceUntilIdle()
        picker.loadMore()
        picker.loadMore()
        advanceUntilIdle()
        assertEquals(listOf("b", "a", "c"), picker.results.map { it.id })
        assertEquals(2, source.requests.size)
        assertFalse(picker.canLoadMore)
    }

    @Test
    fun pickerShowsPlainErrorsAndTriesAgain() = runTest {
        val source = FakeSource().apply { failure = GifSearchException.rateLimited() }
        val picker = GifPicker(source, this)
        advanceUntilIdle()
        assertEquals("Too many GIF searches right now. Try again in a little while.", picker.error)
        assertFalse(picker.isEmpty)
        source.failure = null
        picker.tryAgain()
        advanceUntilIdle()
        assertNull(picker.error)
        assertEquals(1, picker.results.size)

        source.failure = GifSearchException.unavailable()
        picker.loadMore()
        advanceUntilIdle()
        assertEquals("Couldn't load GIFs. Check your connection and try again.", picker.error)
        assertEquals(1, picker.results.size)
        assertFalse(picker.canLoadMore)
        source.failure = null
        picker.tryAgain()
        advanceUntilIdle()
        assertEquals(listOf("1", "2"), picker.results.map { it.id })
    }

    @Test
    fun newSearchReplacesOneStillLoading() = runTest {
        val source = FakeSource()
        val picker = GifPicker(source, this)
        advanceUntilIdle()
        picker.loadMore()
        advanceTimeBy(50)
        picker.onSearchChanged("dog")
        advanceUntilIdle()
        assertEquals(listOf("dog1"), picker.results.map { it.id })
        assertFalse(picker.isLoadingMore)
        source.respond = { _, _ -> page(hasNext = false) }
        picker.onSearchChanged("zzz")
        advanceUntilIdle()
        assertTrue(picker.isEmpty)
    }

    private companion object {
        fun page(vararg ids: String, hasNext: Boolean): GifPage {
            val gif = GifAttachment("https://static.klipy.com/a.gif", 10, 10)
            return GifPage(ids.map { GifResult(it, gif, gif) }, hasNext)
        }
    }
}
