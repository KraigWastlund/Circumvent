package com.ktw.circumvent.ui

import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.snapshotFlow
import com.ktw.circumvent.util.UnreadJump
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.abs

/** Finds a message further back in the chat and scrolls to it. For a list with `reverseLayout`. */
internal class ThreadScroller(private val listState: LazyListState) {
    val height: Int
        get() = with(listState.layoutInfo) { viewportEndOffset - viewportStartOffset }

    /** Offsets in the list count up from the bottom. */
    fun rows(): Map<String, UnreadJump.Row> {
        val layout = listState.layoutInfo
        return layout.visibleItemsInfo.associate { item ->
            val bottom = layout.viewportEndOffset - item.offset
            item.key.toString() to UnreadJump.Row(top = bottom - item.size, bottom = bottom)
        }
    }

    /**
     * Loads older pages until [isLoaded]. False when that gets stuck, or when it says null: there
     * is nothing (left) to load for.
     */
    suspend fun loadOlder(
        state: () -> ThreadState,
        onLoadOlder: () -> Unit,
        isLoaded: (ThreadState) -> Boolean?,
    ): Boolean {
        while (true) {
            val current = state()
            if (isLoaded(current) ?: return false) return true
            onLoadOlder()
            withTimeoutOrNull(LOAD_TIMEOUT_MS) {
                snapshotFlow(state).first { isLoaded(it) == true || it.olderPageCount != current.olderPageCount }
            } ?: return false
        }
    }

    /** Puts a loaded message a bit down the screen, so the one before it shows above it. */
    suspend fun land(state: () -> ThreadState, pendingCount: () -> Int, messageId: (ThreadState) -> String?) {
        // How tall rows are is only known once they are on screen, so this can take a second look.
        repeat(MAX_LANDING_STEPS) {
            val current = state()
            val id = messageId(current) ?: return
            val top = rows()[id]?.top
            if (top == null) {
                val index = pendingCount() + current.messages.asReversed().indexOfFirst { it.id == id }
                // Messages that just loaded have to be laid out first.
                snapshotFlow { listState.layoutInfo.totalItemsCount }.first { it > index }
                listState.animateScrollToItem(index, -height / 2)
            } else {
                val distance = height * LANDING_POSITION - top
                if (distance in -1f..1f) return
                // Less at the beginning or end of the chat: that is as close as it gets.
                if (abs(listState.animateScrollBy(distance)) < abs(distance) - 1) return
            }
        }
    }

    private companion object {
        const val LOAD_TIMEOUT_MS = 10_000L
        const val MAX_LANDING_STEPS = 4
        const val LANDING_POSITION = 0.25f
    }
}
