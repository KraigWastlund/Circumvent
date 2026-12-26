package com.ktw.circumvent.util

import com.google.firebase.Timestamp
import com.ktw.circumvent.model.Message
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Position of a message in its chat's `createdAt` order.
 * @param createdAt As the server stored it. Milliseconds can't hold it exactly.
 */
data class MessageCursor(val id: String, val createdAt: Timestamp)

/** Which part of a chat one listener covers. */
sealed interface MessageRange {
    /** The newest messages, only those after [afterEpochMs] if given; the range moves along as messages arrive. */
    data class Newest(val limit: Int, val afterEpochMs: Long? = null) : MessageRange

    /** This message and everything after it. */
    data class From(val start: MessageCursor) : MessageRange

    /** The messages right before this one. */
    data class Before(val end: MessageCursor, val limit: Int) : MessageRange
}

/**
 * @param messages Oldest first.
 * @param documentCount Documents in the range, including any that couldn't be read as a message.
 * @param oldest The first document, or null when there is none or the server hasn't stamped it yet.
 * @param isFromCache The server hasn't confirmed this; the local copy can miss messages.
 */
data class MessagePageSnapshot(
    val messages: List<Message>,
    val documentCount: Int,
    val oldest: MessageCursor?,
    val isFromCache: Boolean,
)

/**
 * Loads a chat from the newest messages back, a page at a time, and keeps every loaded page live,
 * so edits, deletions and reactions also show on older messages. Same rules as
 * `MessagePager.swift` in the iPhone app, except that a page never has to wait for the user to
 * stop scrolling: the list is anchored at the bottom, so rows added at the top don't move it.
 *
 * The loaded messages never have a gap. The newest page starts as "the newest N", which costs
 * little to open but would let go of its first message when one arrives. Once that happens it
 * becomes "everything from its first message on". Older pages end right before the page after
 * them; messages are never inserted or removed there, so those ranges stay put.
 *
 * Use from the main thread.
 *
 * @param scope Runs the wait for the server.
 * @param cacheFallbackMs How long an older page waits for the server before the local copy is shown.
 * @param listen Starts a listener and returns how to stop it.
 */
class MessagePager(
    private val scope: CoroutineScope,
    private val newestPageSize: Int = NEWEST_PAGE_SIZE,
    private val olderPageSize: Int = OLDER_PAGE_SIZE,
    private val cacheFallbackMs: Long = 3_000,
    private val listen: (MessageRange, (MessagePageSnapshot) -> Unit) -> () -> Unit,
    private val onChange: (Loaded) -> Unit,
) {
    /**
     * @param messages Oldest first.
     * @param hasOlder Whether there may be messages before these.
     * @param olderPageCount Older pages loaded so far. A page can add no messages when this app
     * version can't read any of them.
     */
    data class Loaded(
        val messages: List<Message> = emptyList(),
        val hasOlder: Boolean = false,
        val olderPageCount: Int = 0,
    )

    private class OlderPage(val end: MessageCursor) {
        /** Snapshot from the local copy that isn't shown yet. */
        var waiting: MessagePageSnapshot? = null
        var shown: MessagePageSnapshot? = null
        var cancel: (() -> Unit)? = null
    }

    private var newestMessages: List<Message> = emptyList()

    /** First document of the newest page, from its latest snapshot. */
    private var newestOldest: MessageCursor? = null
    private var newestIsFull = false
    private var newestIsFromCache = true

    /**
     * Where the newest page starts for good: set once the server confirmed it or an older page
     * was loaded before it.
     */
    private var newestStart: MessageCursor? = null

    /** The newest page listens from [newestStart] on instead of to the newest N. */
    private var isAnchored = false

    /** Newest first. */
    private val olderPages = mutableListOf<OlderPage>()

    private var isRunning = false
    private var newestListenerId = 0
    private var cancelNewest: (() -> Unit)? = null

    private val hasOlder: Boolean
        get() {
            val last = olderPages.lastOrNull() ?: return newestIsFull
            return last.shown?.let { it.documentCount >= olderPageSize } ?: true
        }

    fun start() {
        if (isRunning) return
        isRunning = true
        listenToNewest()
    }

    /** Stops listening for good. */
    fun stop() {
        isRunning = false
        cancelNewest?.invoke()
        cancelNewest = null
        olderPages.forEach { it.cancel?.invoke() }
        olderPages.clear()
    }

    /**
     * Loads the page before the oldest loaded message. Does nothing while one is loading or when
     * the beginning of the chat is loaded.
     */
    fun loadOlder() {
        if (!isRunning || !hasOlder) return
        val last = olderPages.lastOrNull()
        val end = if (last != null) {
            // No snapshot shown: still loading.
            last.shown?.oldest ?: return
        } else {
            (newestStart ?: newestOldest ?: return).also { newestStart = it }
        }
        val page = OlderPage(end)
        olderPages += page
        val cancel = listen(MessageRange.Before(end, olderPageSize)) { snapshot ->
            if (isRunning && page in olderPages) olderChanged(page, snapshot)
        }
        if (isRunning && page in olderPages) page.cancel = cancel else cancel()
    }

    private fun listenToNewest() {
        cancelNewest?.invoke()
        cancelNewest = null
        val id = ++newestListenerId
        val start = newestStart
        val range = if (isAnchored && start != null) {
            MessageRange.From(start)
        } else {
            MessageRange.Newest(newestPageSize)
        }
        val cancel = listen(range) { snapshot ->
            if (isRunning && newestListenerId == id) newestChanged(snapshot)
        }
        // The first snapshot may already have replaced this listener.
        if (isRunning && newestListenerId == id) cancelNewest = cancel else cancel()
    }

    private fun newestChanged(snapshot: MessagePageSnapshot) {
        newestIsFromCache = snapshot.isFromCache
        if (isAnchored) {
            newestMessages = snapshot.messages
            report()
            return
        }
        if (newestStart != null && snapshot.documentCount > 0 && snapshot.oldest != newestStart) {
            // Messages arrived and pushed the first ones out of the newest N. Keep those on
            // screen while the listener that covers all of them takes over.
            val current = snapshot.messages.mapTo(HashSet()) { it.id }
            newestMessages = newestMessages.filter { it.id !in current } + snapshot.messages
            isAnchored = true
            report()
            listenToNewest()
            return
        }
        newestMessages = snapshot.messages
        newestOldest = snapshot.oldest
        // Once the start is known, more messages arriving don't mean there are older ones.
        if (newestStart == null) {
            newestIsFull = snapshot.documentCount >= newestPageSize
            if (!snapshot.isFromCache) newestStart = snapshot.oldest
        }
        report()
    }

    private fun olderChanged(page: OlderPage, snapshot: MessagePageSnapshot) {
        // The local copy can have holes, so give the server a moment to answer first.
        // Without a connection there is nothing to wait for.
        if (page.shown == null && snapshot.isFromCache && !newestIsFromCache) {
            val isFirst = page.waiting == null
            page.waiting = snapshot
            if (isFirst) showLocalCopyLater(page)
            return
        }
        show(page, snapshot)
    }

    private fun showLocalCopyLater(page: OlderPage) {
        scope.launch {
            delay(cacheFallbackMs)
            val snapshot = page.waiting
            if (isRunning && page in olderPages && page.shown == null && snapshot != null) show(page, snapshot)
        }
    }

    private fun show(page: OlderPage, snapshot: MessagePageSnapshot) {
        page.waiting = null
        page.shown = snapshot
        // The server filled a hole in the local copy, so the page before this one no longer
        // connects to it. It loads again when scrolled to.
        val next = olderPages.indexOf(page) + 1
        if (next < olderPages.size && olderPages[next].end != snapshot.oldest) {
            val detached = olderPages.subList(next, olderPages.size)
            detached.forEach { it.cancel?.invoke() }
            detached.clear()
        }
        report()
    }

    private fun report() {
        onChange(
            Loaded(
                messages = olderPages.asReversed().flatMap { it.shown?.messages.orEmpty() } + newestMessages,
                hasOlder = hasOlder,
                olderPageCount = olderPages.count { it.shown != null },
            ),
        )
    }

    companion object {
        const val NEWEST_PAGE_SIZE = 50
        const val OLDER_PAGE_SIZE = 100

        /**
         * Whether the list is close enough to its top to load the page before it: less than two
         * screens away, or already there because the messages don't fill the screen.
         * @param isScrolledUp False right after opening, which should read only the newest page.
         */
        fun shouldLoadOlder(rowsAbove: Int, visibleRows: Int, isScrolledUp: Boolean): Boolean =
            visibleRows > 0 && (rowsAbove <= 0 || (isScrolledUp && rowsAbove < visibleRows * 2))
    }
}
