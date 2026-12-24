package com.ktw.circumvent

import com.ktw.circumvent.util.ChatAutoScroll
import com.ktw.circumvent.util.ChatAutoScroll.Action
import com.ktw.circumvent.util.ChatListGeometry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The first part is ported from `ChatAutoScrollTests.swift`; keep them the same. */
class ChatAutoScrollTest {
    private val viewport = 600f

    private data class Row(val id: String, val text: String)

    private val t0 = 1_000_000L

    private fun at(seconds: Number): Long = t0 + (seconds.toDouble() * 1000).toLong()

    private fun makeAtBottom(): ChatAutoScroll {
        val state = ChatAutoScroll()
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 0f, now = t0)
        return state
    }

    /** User scrolled up to read history and let go at `releasedAt` seconds. */
    private fun makeScrolledUp(releasedAt: Int = 0): ChatAutoScroll {
        val state = makeAtBottom()
        state.setUserManipulating(true, now = at(releasedAt - 1))
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 1000f, now = at(releasedAt - 0.5))
        state.setUserManipulating(false, now = at(releasedAt))
        return state
    }

    // At the bottom

    @Test
    fun atBottomNewInformationScrollsImmediately() {
        val state = makeAtBottom()
        assertTrue(state.isAtBottom)
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = t0))
    }

    @Test
    fun atBottomScrollsImmediatelyEvenRightAfterATouch() {
        val state = makeAtBottom()
        state.setUserManipulating(true, now = at(0))
        state.setUserManipulating(false, now = at(1))
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = at(2)))
    }

    @Test
    fun withinToleranceOfBottomCountsAsAtBottom() {
        val state = makeAtBottom()
        state.setUserManipulating(true, now = at(0))
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 60f, now = at(0.2))
        state.setUserManipulating(false, now = at(1))
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = at(2)))
    }

    @Test
    fun arrivingRowDoesNotMakeBottomCountAsScrolledUp() {
        val state = makeAtBottom()
        state.setUserManipulating(true, now = at(0))
        state.setUserManipulating(false, now = at(1))
        // The new row is measured (content grows) before the change is reported.
        state.geometryChanged(contentHeight = 2300f, viewportHeight = viewport, distanceFromBottom = 300f, now = at(2))
        assertTrue(state.isAtBottom)
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = at(2)))
    }

    @Test
    fun threadOpensAtBottom() {
        val state = ChatAutoScroll()
        // iOS 17 lays the content out top-aligned first.
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 1400f, now = t0)
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = t0))
    }

    // Not at the bottom

    @Test
    fun scrolledUpAndIdleFor20SecondsScrollsImmediately() {
        val state = makeScrolledUp(releasedAt = 0)
        assertFalse(state.isAtBottom)
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = at(20)))
        assertEquals(Action.ScrollNow, makeScrolledUp(releasedAt = 0).newInformationBelowFold(now = at(45)))
    }

    @Test
    fun scrolledUpAndActiveWithin20SecondsIsDelayedUntil20SecondsAfterLastTouch() {
        val state = makeScrolledUp(releasedAt = 0)
        assertEquals(Action.ScrollAt(at(20)), state.newInformationBelowFold(now = at(5)))
        assertTrue(state.hasPendingScroll)
        // A timer firing early (or stale) does not scroll yet.
        assertEquals(Action.ScrollAt(at(20)), state.delayElapsed(now = at(10)))
        assertEquals(Action.ScrollNow, state.delayElapsed(now = at(20)))
        assertTrue(state.beginScrollToBottom())
        assertFalse(state.hasPendingScroll)
        assertEquals(Action.None, state.delayElapsed(now = at(21)))
    }

    @Test
    fun touchDuringTheWaitRestartsThe20Seconds() {
        val state = makeScrolledUp(releasedAt = 0)
        assertEquals(Action.ScrollAt(at(20)), state.newInformationBelowFold(now = at(5)))
        assertEquals(Action.None, state.setUserManipulating(true, now = at(12)))
        assertEquals(Action.ScrollAt(at(33)), state.setUserManipulating(false, now = at(13)))
        // The old timer fires: too early now.
        assertEquals(Action.ScrollAt(at(33)), state.delayElapsed(now = at(20)))
        assertEquals(Action.ScrollNow, state.delayElapsed(now = at(33)))
    }

    @Test
    fun stillTouchingWhenTheDelayEndsWaitsForRelease() {
        val state = makeScrolledUp(releasedAt = 0)
        assertEquals(Action.ScrollAt(at(20)), state.newInformationBelowFold(now = at(5)))
        state.setUserManipulating(true, now = at(19))
        assertEquals(Action.None, state.delayElapsed(now = at(20)))
        assertTrue(state.hasPendingScroll)
        assertEquals(Action.ScrollAt(at(45)), state.setUserManipulating(false, now = at(25)))
    }

    @Test
    fun keyboardDoesNotResetTheTimer() {
        val state = makeScrolledUp(releasedAt = 0)
        assertEquals(Action.ScrollAt(at(20)), state.newInformationBelowFold(now = at(5)))
        // Keyboard opens at 10 s and the composer grows at 15 s: viewport changes only.
        assertEquals(Action.None, state.geometryChanged(contentHeight = 2000f, viewportHeight = 300f, distanceFromBottom = 1300f, now = at(10)))
        assertEquals(Action.None, state.geometryChanged(contentHeight = 2000f, viewportHeight = 280f, distanceFromBottom = 1320f, now = at(15)))
        assertEquals(at(0), state.lastUserInteraction)
        assertEquals(Action.ScrollNow, state.delayElapsed(now = at(20)))
    }

    @Test
    fun keyboardWhileIdleScrolledUpStillScrollsImmediately() {
        val state = makeScrolledUp(releasedAt = 0)
        state.geometryChanged(contentHeight = 2000f, viewportHeight = 300f, distanceFromBottom = 1300f, now = at(30))
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = at(31)))
    }

    @Test
    fun userScrollingBackToBottomDuringTheWaitScrollsOnRelease() {
        val state = makeScrolledUp(releasedAt = 0)
        assertEquals(Action.ScrollAt(at(20)), state.newInformationBelowFold(now = at(5)))
        state.setUserManipulating(true, now = at(8))
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 0f, now = at(9))
        assertEquals(Action.ScrollNow, state.setUserManipulating(false, now = at(10)))
    }

    @Test
    fun ownScrollAnimationDoesNotCountAsScrolledUp() {
        val state = makeScrolledUp(releasedAt = 0)
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = at(30)))
        assertTrue(state.beginScrollToBottom())
        // Intermediate offsets of our animation.
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 600f, now = at(30.1))
        assertTrue(state.isAtBottom)
        assertEquals(at(0), state.lastUserInteraction)
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = at(30.15)))
    }

    @Test
    fun userScrollingUpCountsAsNotAtBottom() {
        val state = makeAtBottom()
        state.setUserManipulating(true, now = at(0))
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 400f, now = at(0.5))
        assertFalse(state.isAtBottom)
    }

    // Touching

    @Test
    fun noScrollWhileTouchingThenScrollsOnReleaseAtBottom() {
        val state = makeAtBottom()
        assertEquals(Action.None, state.setUserManipulating(true, now = at(0)))
        assertEquals(Action.None, state.newInformationBelowFold(now = at(1)))
        assertTrue(state.hasPendingScroll)
        assertEquals(Action.ScrollNow, state.setUserManipulating(false, now = at(2)))
        assertTrue(state.beginScrollToBottom())
        assertFalse(state.hasPendingScroll)
    }

    @Test
    fun heldBackScrollFarFromBottomWaits20SecondsAfterRelease() {
        val state = makeAtBottom()
        state.setUserManipulating(true, now = at(0))
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 1200f, now = at(0.5))
        assertEquals(Action.None, state.newInformationBelowFold(now = at(1)))
        assertEquals(Action.ScrollAt(at(23)), state.setUserManipulating(false, now = at(3)))
    }

    @Test
    fun releaseWithoutNewInformationDoesNotScroll() {
        val state = makeAtBottom()
        state.setUserManipulating(true, now = at(0))
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 1200f, now = at(0.5))
        assertEquals(Action.None, state.setUserManipulating(false, now = at(1)))
    }

    @Test
    fun grabbingListBeforeScrollRunsKeepsItPending() {
        val state = makeAtBottom()
        assertEquals(Action.ScrollNow, state.newInformationBelowFold(now = at(0)))
        state.setUserManipulating(true, now = at(0.01))
        assertFalse(state.beginScrollToBottom())
        assertTrue(state.hasPendingScroll)
    }

    // Layout changes

    @Test
    fun contentSettlingAtBottomScrolls() {
        val state = makeAtBottom()
        // e.g. the last photo finished loading and grew by 300pt.
        assertEquals(Action.ScrollNow, state.geometryChanged(contentHeight = 2300f, viewportHeight = viewport, distanceFromBottom = 300f, now = t0))
    }

    @Test
    fun offsetOnlyChangesNeverScroll() {
        val state = makeAtBottom()
        assertEquals(Action.None, state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 50f, now = t0))
        assertEquals(Action.None, state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 500f, now = t0))
    }

    @Test
    fun keyboardKeepsBottomVisibleWhenAtBottom() {
        val state = makeAtBottom()
        assertEquals(Action.ScrollNow, state.geometryChanged(contentHeight = 2000f, viewportHeight = 300f, distanceFromBottom = 300f, now = t0))
        assertTrue(state.beginScrollToBottom())
        // Composer grows by a line.
        state.geometryChanged(contentHeight = 2000f, viewportHeight = 300f, distanceFromBottom = 0f, now = t0)
        assertEquals(Action.ScrollNow, state.geometryChanged(contentHeight = 2000f, viewportHeight = 280f, distanceFromBottom = 20f, now = t0))
        assertNull(state.lastUserInteraction)
    }

    /** Android only: its list holds its bottom edge in place (#176). */
    @Test
    fun typingDoesNotMoveAListThatKeepsItsBottomEdge() {
        val state = ChatAutoScroll(listKeepsBottomEdge = true)
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 0f, now = t0)
        // Scrolled up a little, which still counts as at the bottom.
        state.setUserManipulating(true, now = at(0))
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 40f, now = at(0.5))
        state.setUserManipulating(false, now = at(1))
        // The keyboard opens, then the message box grows and shrinks.
        for (height in listOf(300f, 280f, 300f)) {
            assertEquals(Action.None, state.geometryChanged(contentHeight = 2000f, viewportHeight = height, distanceFromBottom = 40f, now = at(30)))
        }
        assertFalse(state.hasPendingScroll)
        // Messages that change size or come in still scroll.
        assertEquals(Action.ScrollNow, state.geometryChanged(contentHeight = 2100f, viewportHeight = 300f, distanceFromBottom = 140f, now = at(31)))
    }

    @Test
    fun olderHistoryGrowingContentWhileScrolledUpDoesNotScroll() {
        val state = makeScrolledUp()
        assertEquals(Action.None, state.geometryChanged(contentHeight = 3000f, viewportHeight = viewport, distanceFromBottom = 1000f, now = at(30)))
    }

    // Change detection

    @Test
    fun changedIdsIncludesNewAndEditedRows() {
        val old = listOf(Row(id = "a", text = "1"), Row(id = "b", text = "2"))
        val new = listOf(Row(id = "a", text = "1"), Row(id = "b", text = "2 👍"), Row(id = "c", text = "3"))
        assertEquals(listOf("b", "c"), ChatAutoScroll.changedIds(old, new, Row::id))
    }

    @Test
    fun changedIdsIgnoresOlderHistoryPagedInAbove() {
        val old = listOf(Row(id = "c", text = "3"), Row(id = "d", text = "4"))
        val new = listOf(Row(id = "a", text = "1"), Row(id = "b", text = "2"), Row(id = "c", text = "3"), Row(id = "d", text = "4"))
        assertEquals(emptyList<String>(), ChatAutoScroll.changedIds(old, new, Row::id))
    }

    @Test
    fun changedIdsOnFirstLoadIsEverything() {
        val new = listOf(Row(id = "a", text = "1"), Row(id = "b", text = "2"))
        assertEquals(listOf("a", "b"), ChatAutoScroll.changedIds(emptyList(), new, Row::id))
    }

    @Test
    fun newRowAfterLaidOutRowsIsBelowFold() {
        assertTrue(ChatAutoScroll.hasChangesBelowFold(
            changedIds = listOf("d"),
            orderedIds = listOf("a", "b", "c", "d"),
            rowBelowFold = mapOf("b" to false, "c" to false)
        ))
    }

    @Test
    fun changeToRowPartlyBelowFoldCounts() {
        assertTrue(ChatAutoScroll.hasChangesBelowFold(
            changedIds = listOf("c"),
            orderedIds = listOf("a", "b", "c"),
            rowBelowFold = mapOf("b" to false, "c" to true)
        ))
    }

    @Test
    fun changeToVisibleOrAboveRowDoesNotCount() {
        // "b" fully visible, "a" scrolled off the top (not laid out).
        assertFalse(ChatAutoScroll.hasChangesBelowFold(
            changedIds = listOf("a", "b"),
            orderedIds = listOf("a", "b", "c"),
            rowBelowFold = mapOf("b" to false, "c" to false)
        ))
    }

    @Test
    fun nothingLaidOutYetCountsAsBelowFold() {
        assertTrue(ChatAutoScroll.hasChangesBelowFold(changedIds = listOf("a"), orderedIds = listOf("a"), rowBelowFold = emptyMap()))
        assertFalse(ChatAutoScroll.hasChangesBelowFold(changedIds = emptyList(), orderedIds = listOf("a"), rowBelowFold = emptyMap()))
    }

    // Jumping to a quoted message

    @Test
    fun jumpFromTheBottomIsNotPulledBackWhenRowsAreMeasured() {
        val state = makeAtBottom()
        state.beginJump(now = at(0))
        assertEquals(Action.None, state.geometryChanged(contentHeight = 2200f, viewportHeight = viewport, distanceFromBottom = 40f, now = at(0.1)))
        assertEquals(Action.None, state.geometryChanged(contentHeight = 2500f, viewportHeight = viewport, distanceFromBottom = 900f, now = at(0.2)))
        assertEquals(Action.None, state.endJump(now = at(1)))
        assertFalse(state.isAtBottom)
        assertFalse(state.hasPendingScroll)
        // A new message leaves the reader at the quoted one for the grace period.
        assertEquals(Action.ScrollAt(at(20)), state.newInformationBelowFold(now = at(5)))
    }

    @Test
    fun jumpThatEndsAtTheBottomKeepsFollowingNewMessages() {
        val state = makeAtBottom()
        state.beginJump(now = at(0))
        assertEquals(Action.ScrollAt(at(20)), state.newInformationBelowFold(now = at(0.5)))
        assertEquals(Action.ScrollNow, state.endJump(now = at(1)))
        assertTrue(state.isAtBottom)
    }

    @Test
    fun touchingTheListEndsTheJump() {
        val state = makeAtBottom()
        state.beginJump(now = at(0))
        state.geometryChanged(contentHeight = 2000f, viewportHeight = viewport, distanceFromBottom = 500f, now = at(0.1))
        state.setUserManipulating(true, now = at(0.2))
        assertFalse(state.jumpInFlight)
        assertFalse(state.isAtBottom)
        assertEquals(Action.None, state.endJump(now = at(1)))
    }

    // Android only

    @Test
    fun menuHoldsTheScrollUntilItCloses() {
        val state = makeAtBottom()
        state.setMenuOpen(true, now = at(0))
        assertEquals(Action.None, state.newInformationBelowFold(now = at(1)))
        assertFalse(state.beginScrollToBottom())
        assertEquals(Action.ScrollNow, state.setMenuOpen(false, now = at(2)))
    }

    @Test
    fun restoredScrolledUpListWaitsLikeAfterATouch() {
        val state = ChatAutoScroll()
        state.restoreScrolledUp(now = at(0))
        state.geometryChanged(contentHeight = 1f, viewportHeight = viewport, distanceFromBottom = 900f, now = at(0))
        assertEquals(Action.ScrollAt(at(20)), state.newInformationBelowFold(now = at(5)))
    }

    private fun row(id: String, index: Int, offset: Float, height: Float = 60f) =
        ChatListGeometry.Row(id, index, offset, height)

    /** Feeds the rows on screen to the rules, as the message list does. */
    private fun ChatAutoScroll.layout(
        geometry: ChatListGeometry,
        rowCount: Int,
        vararg rows: ChatListGeometry.Row,
        viewportHeight: Float = viewport,
    ): Action {
        geometry.update(rows.toList(), rowCount, spacing = 8f)
        return geometryChanged(geometry.contentHeight, viewportHeight, geometry.distanceFromBottom, now = t0)
    }

    @Test
    fun messageArrivingBelowKeepsTheListAtTheBottomAndScrolls() {
        val state = ChatAutoScroll()
        val geometry = ChatListGeometry()
        state.layout(geometry, 9, row("i", 0, 0f), row("h", 1, 68f))
        // The list holds still, so the new (tall) row 0 is hidden below.
        val action = state.layout(geometry, 10, row("i", 1, 0f, 200f), row("h", 2, 208f))
        assertTrue(geometry.distanceFromBottom > ChatAutoScroll.BOTTOM_TOLERANCE)
        assertTrue(state.isAtBottom)
        assertEquals(Action.ScrollNow, action)
    }

    @Test
    fun scrollingToRowsNotSeenBeforeCountsAsScrollingUp() {
        val state = ChatAutoScroll()
        val geometry = ChatListGeometry()
        state.layout(geometry, 9, row("i", 0, 0f), row("h", 1, 68f))
        assertEquals(Action.None, state.layout(geometry, 9, row("h", 1, -40f), row("g", 2, 28f, 300f)))
        assertFalse(state.isAtBottom)
        assertEquals(mapOf("h" to true, "g" to false), geometry.rowBelowFold)
        // A message arriving now doesn't move the reader.
        assertEquals(Action.None, state.layout(geometry, 10, row("h", 2, -40f), row("g", 3, 28f, 300f)))
        assertFalse(state.isAtBottom)
    }

    @Test
    fun keyboardLeavesABottomAnchoredListAtTheBottom() {
        val state = ChatAutoScroll()
        val geometry = ChatListGeometry()
        state.layout(geometry, 9, row("i", 0, 0f), row("h", 1, 68f))
        assertEquals(Action.None, state.layout(geometry, 9, row("i", 0, 0f), viewportHeight = 300f))
        assertTrue(state.isAtBottom)
    }

    @Test
    fun onlyRowsPartlyBelowTheFoldCountAsGrowingThere() {
        val geometry = ChatListGeometry()
        geometry.update(listOf(row("b", 1, -20f), row("a", 2, 48f)), rowCount = 3, spacing = 8f)
        assertFalse(geometry.update(listOf(row("b", 1, -20f), row("a", 2, 48f, 90f)), rowCount = 3, spacing = 8f))
        assertTrue(geometry.update(listOf(row("b", 1, -20f, 90f), row("a", 2, 78f, 90f)), rowCount = 3, spacing = 8f))
    }

    @Test
    fun emptyListIsAtTheBottom() {
        val geometry = ChatListGeometry()
        geometry.update(emptyList(), rowCount = 0, spacing = 8f)
        assertEquals(0f, geometry.distanceFromBottom, 0f)
    }
}
