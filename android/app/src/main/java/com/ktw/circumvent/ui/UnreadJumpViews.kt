package com.ktw.circumvent.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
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
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.util.UnreadJump
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.abs

/** Watches where the last read message is, and scrolls to it. For a list with `reverseLayout`. */
internal class UnreadJumpController(
    private val listState: LazyListState,
    private val autoScroll: ChatAutoScrollController,
) {
    private data class Look(
        val unread: UnreadJump,
        val messages: List<Message>,
        val rows: Map<String, UnreadJump.Row>,
        val height: Int,
        /** Or about to: the scroll to new messages waits until they are laid out. */
        val isMoving: Boolean,
        val isUserManipulating: Boolean,
    )

    /** The spot is above the visible part of the chat. */
    var isAbove by mutableStateOf(false)
        private set

    /** Older messages are loading to get to the spot. */
    var isLoading by mutableStateOf(false)
        private set

    private var job: Job? = null

    /** Runs while the list is on screen. */
    suspend fun followLayout(state: () -> ThreadState, onVisited: () -> Unit) {
        snapshotFlow { look(state()) }.collectLatest { look ->
            if (!look.unread.isWaiting) {
                isAbove = false
                return@collectLatest
            }
            // Scrolled up to it, maybe just past it. A finger that is on the list while the missed
            // messages come in, where the last read one still is, doesn't count.
            if (isAbove && look.isUserManipulating && look.unread.isOnScreen(look.rows, look.height)) {
                onVisited()
                return@collectLatest
            }
            if (look.isMoving) return@collectLatest
            val position = look.unread.position(look.messages, look.rows, look.height)
            if (position == UnreadJump.Position.ABOVE) isAbove = true
            // Other than that only where the list comes to rest counts: when messages come in,
            // the old ones are still there for a moment before it scrolls to the bottom.
            // New messages also wait for the finger to lift before the list scrolls to them.
            if (look.isUserManipulating) return@collectLatest
            delay(SETTLE_MS)
            // A slow phone can take longer than that to draw the new messages. Whatever is
            // different by now comes in as the next look.
            if (look(state()) != look) return@collectLatest
            if (position == UnreadJump.Position.ON_SCREEN) onVisited()
            if (position == UnreadJump.Position.BELOW) isAbove = false
        }
    }

    private fun look(state: ThreadState) = Look(
        state.unread,
        state.messages,
        if (state.unread.isWaiting) rows() else emptyMap(),
        height,
        isMoving = listState.isScrollInProgress || autoScroll.isScrollingToBottom,
        isUserManipulating = autoScroll.isUserManipulating,
    )

    /**
     * Scrolls to where the user left off, loading back to it first.
     * @param pendingCount Rows below the messages.
     */
    fun jump(scope: CoroutineScope, state: () -> ThreadState, pendingCount: () -> Int, onLoadOlder: () -> Unit) {
        job?.cancel()
        job = scope.launch {
            isLoading = true
            val isLoaded = try {
                loadOlder(state, onLoadOlder)
            } finally {
                isLoading = false
            }
            if (!isLoaded || autoScroll.isUserManipulating) return@launch
            autoScroll.jump(scope) { land(state, pendingCount) }
        }
    }

    /** Loads older pages until the spot is there. False when that gets stuck. */
    private suspend fun loadOlder(state: () -> ThreadState, onLoadOlder: () -> Unit): Boolean {
        while (true) {
            val current = state()
            val spot = current.unread.spot ?: return false
            if (spot.isLoaded) return true
            onLoadOlder()
            withTimeoutOrNull(LOAD_TIMEOUT_MS) {
                snapshotFlow(state).first {
                    it.unread.spot?.isLoaded == true || it.olderPageCount != current.olderPageCount
                }
            } ?: return false
        }
    }

    /** Puts the first unread message a bit down the screen, so the last read one shows above it. */
    private suspend fun land(state: () -> ThreadState, pendingCount: () -> Int) {
        // How tall rows are is only known once they are on screen, so this can take a second look.
        repeat(MAX_LANDING_STEPS) {
            val current = state()
            val id = current.unread.dividerId ?: return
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

    private val height: Int
        get() = with(listState.layoutInfo) { viewportEndOffset - viewportStartOffset }

    /** Offsets in the list count up from the bottom. */
    private fun rows(): Map<String, UnreadJump.Row> {
        val layout = listState.layoutInfo
        return layout.visibleItemsInfo.associate { item ->
            val bottom = layout.viewportEndOffset - item.offset
            item.key.toString() to UnreadJump.Row(top = bottom - item.size, bottom = bottom)
        }
    }

    private companion object {
        const val SETTLE_MS = 300L
        const val LOAD_TIMEOUT_MS = 10_000L
        const val MAX_LANDING_STEPS = 4
        const val LANDING_POSITION = 0.25f
    }
}

/** Floats over the messages while the last read one is further up. */
@Composable
internal fun JumpToLastRead(
    listState: LazyListState,
    autoScroll: ChatAutoScrollController,
    state: ThreadState,
    pendingCount: Int,
    onLoadOlder: () -> Unit,
    onVisited: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val controller = remember(listState, autoScroll) { UnreadJumpController(listState, autoScroll) }
    val scope = rememberCoroutineScope()
    val currentState by rememberUpdatedState(state)
    val currentPendingCount by rememberUpdatedState(pendingCount)
    val currentOnVisited by rememberUpdatedState(onVisited)
    LaunchedEffect(controller) { controller.followLayout({ currentState }) { currentOnVisited() } }
    AnimatedVisibility(
        visible = controller.isAbove && state.unread.isWaiting,
        modifier = modifier,
        enter = fadeIn(),
        exit = fadeOut(),
    ) {
        JumpToLastReadButton(isLoading = controller.isLoading) {
            controller.jump(scope, { currentState }, { currentPendingCount }, onLoadOlder)
        }
    }
}

@Composable
private fun JumpToLastReadButton(isLoading: Boolean, onClick: () -> Unit) {
    val label = if (isLoading) "Loading older messages" else "Jump to last read message"
    Surface(
        onClick = onClick,
        enabled = !isLoading,
        shape = CircleShape,
        color = MaterialTheme.colorScheme.primary,
        contentColor = MaterialTheme.colorScheme.onPrimary,
        shadowElevation = 4.dp,
        modifier = Modifier.semantics { contentDescription = label },
    ) {
        Row(
            Modifier
                .heightIn(min = 40.dp)
                .padding(horizontal = 16.dp, vertical = 8.dp)
                .clearAndSetSemantics {},
            horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (isLoading) {
                CircularProgressIndicator(Modifier.size(18.dp), color = LocalContentColor.current, strokeWidth = 2.dp)
            } else {
                Icon(Icons.Filled.ArrowUpward, contentDescription = null, Modifier.size(18.dp))
            }
            Text("Last read", style = MaterialTheme.typography.labelLarge)
        }
    }
}

/** Above the first message that arrived since the user last read the chat. */
@Composable
internal fun UnreadDivider() {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp)
            .clearAndSetSemantics {
                contentDescription = "Unread messages"
                heading()
            },
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        HorizontalDivider(Modifier.weight(1f), color = MaterialTheme.colorScheme.primary)
        Text(
            "Unread",
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.photoChip(),
        )
        HorizontalDivider(Modifier.weight(1f), color = MaterialTheme.colorScheme.primary)
    }
}
