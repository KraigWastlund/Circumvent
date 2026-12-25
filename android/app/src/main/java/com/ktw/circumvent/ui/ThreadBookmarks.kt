package com.ktw.circumvent.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Bookmark
import com.ktw.circumvent.model.Message
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

/** In the small print of a bookmarked message. Only the person who bookmarked it sees it. */
internal const val BOOKMARKED_LABEL = "Bookmarked"

/**
 * What a chat needs for bookmarks.
 *
 * @property ids The messages this person bookmarked, in any chat.
 * @property opening The bookmarked message to go to, after a tap in Bookmarks.
 * @property onOpened The chat went to [opening], or couldn't.
 */
class ThreadBookmarks(
    val ids: Set<String>,
    val onAdd: (Message) -> Unit,
    val onRemove: (messageId: String) -> Unit,
    val opening: Bookmark?,
    val onOpened: (Bookmark) -> Unit,
) {
    fun toggle(message: Message) = if (message.id in ids) onRemove(message.id) else onAdd(message)
}

/** Goes to a bookmarked message and lights it up for a moment. */
internal class BookmarkJump(listState: LazyListState, private val autoScroll: ChatAutoScrollController) {
    private val scroller = ThreadScroller(listState)
    private val glow = Animatable(0f)

    var isLoading by mutableStateOf(false)
        private set
    private var glowingId by mutableStateOf<String?>(null)

    /** Loads the chat back to the message. False when it can't be found. */
    suspend fun find(messageId: String, state: () -> ThreadState, onLoadOlder: () -> Unit): Boolean {
        isLoading = true
        return try {
            // The chat may only just have been opened.
            withTimeoutOrNull(OPEN_TIMEOUT_MS) { snapshotFlow(state).first { it.messages.isNotEmpty() } } != null &&
                scroller.loadOlder(state, onLoadOlder) { current -> isLoaded(messageId, current) }
        } finally {
            isLoading = false
        }
    }

    /** Ends early when the user takes hold of the list. */
    suspend fun goTo(messageId: String, scope: CoroutineScope, state: () -> ThreadState, pendingCount: () -> Int) {
        // They started reading something else meanwhile.
        if (autoScroll.isUserManipulating) return
        autoScroll.jump(scope) { scroller.land(state, pendingCount) { messageId } }
        glow(messageId)
    }

    private suspend fun glow(messageId: String) {
        glowingId = messageId
        try {
            glow.snapTo(1f)
            delay(GLOW_MS)
            glow.animateTo(0f, tween(durationMillis = 600))
        } finally {
            if (glowingId == messageId) glowingId = null
        }
    }

    fun glowModifier(messageId: String, color: Color): Modifier =
        if (messageId != glowingId) {
            Modifier
        } else {
            Modifier.drawBehind {
                drawRoundRect(color, alpha = 0.25f * glow.value, cornerRadius = CornerRadius(12.dp.toPx()))
            }
        }

    companion object {
        private const val OPEN_TIMEOUT_MS = 15_000L
        private const val GLOW_MS = 1_200L

        /** Null when the whole chat is loaded and the message isn't there. */
        fun isLoaded(messageId: String, state: ThreadState): Boolean? = when {
            state.messages.any { it.id == messageId } -> true
            state.hasOlderMessages -> false
            else -> null
        }
    }
}

/** Runs the jump to [ThreadBookmarks.opening], and says so while that takes a moment. */
@Composable
internal fun JumpToBookmark(
    jump: BookmarkJump,
    bookmarks: ThreadBookmarks,
    state: ThreadState,
    pendingCount: Int,
    onLoadOlder: () -> Unit,
    onError: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val scope = rememberCoroutineScope()
    val currentState by rememberUpdatedState(state)
    val currentPendingCount by rememberUpdatedState(pendingCount)
    var found by remember { mutableStateOf<Bookmark?>(null) }
    val opening = bookmarks.opening
    LaunchedEffect(jump, opening) {
        if (opening == null) return@LaunchedEffect
        val isFound = jump.find(opening.messageId, { currentState }, onLoadOlder)
        if (isFound) found = opening else onError("Couldn't find that message. Check your connection and try again.")
        bookmarks.onOpened(opening)
    }
    // On its own, because `onOpened` takes `opening` away, which ends the effect above.
    LaunchedEffect(jump, found) {
        val target = found ?: return@LaunchedEffect
        try {
            jump.goTo(target.messageId, scope, { currentState }, { currentPendingCount })
        } finally {
            // Unless another one took its place.
            if (found == target) found = null
        }
    }
    if (jump.isLoading) {
        Surface(modifier.semantics { liveRegion = LiveRegionMode.Polite }, shape = CircleShape, shadowElevation = 4.dp) {
            Row(
                Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                Text("Finding the message…", style = MaterialTheme.typography.labelLarge)
            }
        }
    }
}
