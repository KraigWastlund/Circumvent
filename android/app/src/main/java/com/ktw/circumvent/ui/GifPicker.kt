package com.ktw.circumvent.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GifSearchException
import com.ktw.circumvent.data.GifSource
import com.ktw.circumvent.util.GifResult
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** What the open GIF picker shows: trending GIFs, or those for what is typed in the search box. */
class GifPicker(private val source: GifSource, private val scope: CoroutineScope) {
    var searchText by mutableStateOf("")
        private set

    /** In KLIPY's order. */
    var results by mutableStateOf(emptyList<GifResult>())
        private set

    /** The search [results] belong to; null before the first load. */
    var loadedQuery by mutableStateOf<String?>(null)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var isLoadingMore by mutableStateOf(false)
        private set
    private var nextPage by mutableStateOf<Int?>(null)
    private var firstPageJob: Job? = null
    private var morePagesJob: Job? = null

    private val query get() = searchText.trim()

    val isEmpty: Boolean get() = results.isEmpty() && error == null && loadedQuery == query
    val canLoadMore: Boolean
        get() = nextPage != null && !isLoadingMore && error == null && loadedQuery == query

    init {
        loadFirstPage()
    }

    fun onSearchChanged(text: String) {
        val before = query
        searchText = text
        if (query != before) loadFirstPage()
    }

    fun tryAgain() {
        if (results.isEmpty()) {
            loadFirstPage()
        } else {
            error = null
            loadMore()
        }
    }

    fun loadMore() {
        if (!canLoadMore) return
        val page = nextPage ?: return
        val query = query
        isLoadingMore = true
        morePagesJob = scope.launch {
            try {
                val more = source.page(query, page)
                results = unique(results + more.results)
                nextPage = if (more.hasNext) page + 1 else null
            } catch (failure: GifSearchException) {
                error = failure.message
            }
            isLoadingMore = false
        }
    }

    /** Says which GIF was sent, which improves KLIPY's results. */
    fun reportShare(gif: GifResult) {
        val query = loadedQuery.orEmpty()
        scope.launch { source.reportShare(gif.id, query) }
    }

    fun close() {
        firstPageJob?.cancel()
        morePagesJob?.cancel()
    }

    private fun loadFirstPage() {
        close()
        isLoadingMore = false
        val query = query
        // Typed back to what is showing.
        if (query == loadedQuery && error == null) return
        firstPageJob = scope.launch {
            // Wait for a pause in typing, so each letter isn't its own search.
            if (loadedQuery != null && loadedQuery != query && query.isNotEmpty()) delay(TYPING_PAUSE_MS)
            error = null
            // Shows that it's loading, also when this search is tried again.
            if (results.isEmpty()) loadedQuery = null
            try {
                val page = source.page(query, 1)
                results = unique(page.results)
                nextPage = if (page.hasNext) 2 else null
            } catch (failure: GifSearchException) {
                results = emptyList()
                nextPage = null
                error = failure.message
            }
            loadedQuery = query
        }
    }

    /** Trending can shift between pages and repeat a GIF. */
    private fun unique(results: List<GifResult>) = results.distinctBy { it.id }

    companion object {
        const val TYPING_PAUSE_MS = 450L
    }
}
