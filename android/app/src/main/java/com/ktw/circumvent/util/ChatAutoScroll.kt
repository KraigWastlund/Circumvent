package com.ktw.circumvent.util

import kotlin.math.abs

/**
 * Decides when the chat thread should scroll itself to the bottom.
 * Same rules as `ChatAutoScroll.swift` in the iPhone app:
 * - New information below the visible area while the list is at the bottom: scroll right away,
 *   unless the user is touching the list.
 * - New information below the visible area while the list is NOT at the bottom: scroll right away
 *   only if the user has not touched or scrolled the list for [IDLE_GRACE_MS]. Otherwise wait
 *   until then and scroll if they are still not touching. Touching again restarts the wait.
 * - Keyboard use, typing and composer growth do not count as touching.
 *
 * No views and no clock of its own (callers pass `now` in milliseconds), so it can be unit tested.
 * Distances and heights are in dp.
 */
class ChatAutoScroll(
    /**
     * The list holds its bottom edge in place by itself when the keyboard opens or the message box
     * grows, so that is never a reason to scroll: typing must not move the thread.
     */
    private val listKeepsBottomEdge: Boolean = false,
) {
    /** What the view should do. */
    sealed interface Action {
        data object None : Action

        /** Scroll to the bottom now. */
        data object ScrollNow : Action

        /** Call [delayElapsed] at this moment (it decides whether to scroll then). */
        data class ScrollAt(val atMs: Long) : Action
    }

    var isUserManipulating = false
        private set

    /** A message's long-press menu is open. The list stays still until it closes. */
    var isMenuOpen = false
        private set

    /** New information arrived that has not been scrolled to yet. */
    var hasPendingScroll = false
        private set

    var distanceFromBottom = 0f
        private set

    /**
     * Whether the list is resting at the bottom. Only scrolling (offset-only changes) can move it
     * away; new rows or the keyboard do not. The thread opens at the bottom.
     */
    var isAtBottom = true
        private set

    /** Start or end of the user's most recent touch / drag / fling. */
    var lastUserInteraction: Long? = null
        private set

    /** Our own scroll to a message the user picked is in flight; nothing may pull the list back down. */
    var jumpInFlight = false
        private set

    /** Our own scroll to the bottom is in flight; its offsets are not the user scrolling up. */
    private var programmaticScrollInFlight = false
    private var contentHeight: Float? = null
    private var viewportHeight: Float? = null

    /** Call when new information appeared below the visible area (see [hasChangesBelowFold]). */
    fun newInformationBelowFold(now: Long): Action {
        hasPendingScroll = true
        return evaluatePending(now)
    }

    /**
     * Call whenever the scroll geometry changes.
     * @param distanceFromBottom Content hidden below the visible area (<= 0 at the bottom).
     */
    fun geometryChanged(contentHeight: Float, viewportHeight: Float, distanceFromBottom: Float, now: Long): Action {
        val oldContent = this.contentHeight
        val oldViewport = this.viewportHeight
        val firstMeasurement = oldContent == null || oldViewport == null
        val contentChanged = oldContent != null && abs(oldContent - contentHeight) > 0.5f
        val sizeChanged = contentChanged || (oldViewport != null && abs(oldViewport - viewportHeight) > 0.5f)
        val wasAtBottom = this.distanceFromBottom <= BOTTOM_TOLERANCE
        this.contentHeight = contentHeight
        this.viewportHeight = viewportHeight
        this.distanceFromBottom = distanceFromBottom

        // Where the list ends up is settled in `endJump`.
        if (jumpInFlight) return Action.None

        if (distanceFromBottom <= BOTTOM_TOLERANCE) {
            isAtBottom = true
            programmaticScrollInFlight = false
        } else if (!sizeChanged && !firstMeasurement && !programmaticScrollInFlight) {
            // Offset-only change while not ours: the user scrolled away from the bottom.
            isAtBottom = false
        }

        // Size changes while at the bottom (keyboard, composer, a row settling) keep the bottom visible.
        val needsScroll = if (listKeepsBottomEdge) contentChanged else sizeChanged
        if (!needsScroll || !wasAtBottom || distanceFromBottom <= 1f) return Action.None
        return newInformationBelowFold(now)
    }

    /**
     * Call when the user starts or stops touching / dragging / flinging the message list.
     * Keyboard focus, typing and our own scrolls must NOT be reported here.
     */
    fun setUserManipulating(manipulating: Boolean, now: Long): Action {
        if (manipulating == isUserManipulating) return Action.None
        isUserManipulating = manipulating
        lastUserInteraction = now
        if (manipulating) {
            programmaticScrollInFlight = false
            if (jumpInFlight) {
                jumpInFlight = false
                isAtBottom = distanceFromBottom <= BOTTOM_TOLERANCE
            }
            return Action.None
        }
        return evaluatePending(now)
    }

    /** Call when a message's long-press menu opens or closes. Scrolls wait until it closes. */
    fun setMenuOpen(open: Boolean, now: Long): Action {
        if (open == isMenuOpen) return Action.None
        isMenuOpen = open
        return evaluatePending(now)
    }

    /** Call when a [Action.ScrollAt] moment has come (a late or stale timer is fine). */
    fun delayElapsed(now: Long): Action = evaluatePending(now)

    /**
     * Call right before actually scrolling to the bottom. Returns false (and keeps the scroll
     * pending) when the user grabbed the list or opened a message's menu in the meantime.
     */
    fun beginScrollToBottom(): Boolean {
        if (isUserManipulating || isMenuOpen) {
            hasPendingScroll = true
            return false
        }
        hasPendingScroll = false
        isAtBottom = true
        programmaticScrollInFlight = true
        return true
    }

    /**
     * Call right before scrolling to a message the user picked. Counts as the user scrolling
     * there: new messages leave them at it for the grace period.
     */
    fun beginJump(now: Long) {
        jumpInFlight = true
        programmaticScrollInFlight = false
        hasPendingScroll = false
        isAtBottom = false
        lastUserInteraction = now
    }

    /** Call when the scroll to that message has settled. */
    fun endJump(now: Long): Action {
        if (!jumpInFlight) return Action.None
        jumpInFlight = false
        isAtBottom = distanceFromBottom <= BOTTOM_TOLERANCE
        return evaluatePending(now)
    }

    /** Call when the list comes back scrolled up, e.g. after the phone was rotated. */
    fun restoreScrolledUp(now: Long) {
        isAtBottom = false
        lastUserInteraction = now
    }

    private fun evaluatePending(now: Long): Action {
        if (!hasPendingScroll || isUserManipulating || isMenuOpen) return Action.None
        if (isAtBottom) return Action.ScrollNow
        val graceEnd = lastUserInteraction?.plus(IDLE_GRACE_MS)
        return if (graceEnd != null && graceEnd > now) Action.ScrollAt(graceEnd) else Action.ScrollNow
    }

    companion object {
        /** How close to the bottom counts as "at the bottom". */
        const val BOTTOM_TOLERANCE = 80f

        /** How long after the user's last touch / scroll a scrolled-up list may be moved for them. */
        const val IDLE_GRACE_MS = 20_000L

        /**
         * Rows that are new or whose content changed, ignoring rows added above the previously
         * first row (older history) and rows that were removed.
         */
        fun <Row> changedIds(old: List<Row>, new: List<Row>, id: (Row) -> String): List<String> {
            val oldById = old.associateBy(id)
            val firstId = old.firstOrNull()?.let(id)
            val start = new.indexOfFirst { id(it) == firstId }.coerceAtLeast(0)
            return new.drop(start).filter { oldById[id(it)] != it }.map(id)
        }

        /**
         * Whether any changed row is at least partly below the visible area.
         * @param orderedIds All rows, top to bottom.
         * @param rowBelowFold For laid-out rows: true when part of the row is hidden below the
         * visible area. Other rows count as below when they come after every laid-out row.
         */
        fun hasChangesBelowFold(
            changedIds: List<String>,
            orderedIds: List<String>,
            rowBelowFold: Map<String, Boolean>,
        ): Boolean {
            if (changedIds.isEmpty()) return false
            val indexById = orderedIds.withIndex().associate { (index, id) -> id to index }
            val lastLaidOut = rowBelowFold.keys.mapNotNull { indexById[it] }.maxOrNull() ?: -1
            return changedIds.any { id ->
                rowBelowFold[id] ?: indexById[id]?.let { it > lastLaidOut } ?: false
            }
        }
    }
}

/**
 * Turns what a bottom-anchored lazy list reports (only the rows on screen) into what
 * [ChatAutoScroll] needs. Row 0 is the newest message, at the bottom.
 */
class ChatListGeometry {
    /** @param offset From the bottom of the visible area up to the row's bottom edge; negative when cut off. */
    data class Row(val id: String, val index: Int, val offset: Float, val height: Float)

    /**
     * Not the real height, which a lazy list doesn't know: it changes when rows are added, removed
     * or resized, and stays the same when scrolling only brings other rows on screen.
     */
    var contentHeight = 0f
        private set

    /** Content hidden below the visible area, estimated when whole rows are hidden. */
    var distanceFromBottom = 0f
        private set

    /** Rows on screen: true when part of the row is hidden below the visible area. */
    var rowBelowFold: Map<String, Boolean> = emptyMap()
        private set

    private var rows: Map<String, Row> = emptyMap()
    private var rowCount = 0

    /** Returns true when a row that is partly below the visible area grew. */
    fun update(visible: List<Row>, rowCount: Int, spacing: Float): Boolean {
        val kept = visible.mapNotNull { row -> rows[row.id]?.let { it to row } }
        val rowsAddedOrRemoved = rowCount != this.rowCount || kept.any { (old, new) -> old.index != new.index }
        val resized = kept.any { (old, new) -> abs(old.height - new.height) > 0.5f }
        if (rowsAddedOrRemoved || resized) contentHeight += 1f

        val lowest = visible.minByOrNull { it.index }
        distanceFromBottom = if (lowest == null) {
            0f
        } else {
            val averageHeight = visible.map { it.height }.average().toFloat()
            maxOf(0f, -lowest.offset) + lowest.index * (averageHeight + spacing)
        }
        rowBelowFold = visible.associate { it.id to (it.offset < -0.5f) }
        rows = visible.associateBy { it.id }
        this.rowCount = rowCount
        return kept.any { (old, new) -> new.height > old.height + 1f && new.offset < -0.5f }
    }
}
