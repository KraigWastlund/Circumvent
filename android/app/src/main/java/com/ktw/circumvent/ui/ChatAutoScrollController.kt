package com.ktw.circumvent.ui

import android.os.SystemClock
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.util.ChatAutoScroll
import com.ktw.circumvent.util.ChatListGeometry
import com.ktw.circumvent.util.PendingMedia
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.ThreadLift
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Connects [ChatAutoScroll] to the message list. The list must use `reverseLayout`, newest message
 * first: it then opens at the bottom and stays there when the keyboard opens.
 */
class ChatAutoScrollController(
    private val listState: LazyListState,
    private var messages: List<Message>,
    pendingMedia: List<PendingMedia> = emptyList(),
) {
    /** What decides the height of a row for something still being sent. Not its upload progress. */
    private data class PendingRow(val id: String, val width: Int?, val height: Int?, val hasFailed: Boolean) {
        constructor(item: PendingMedia) : this(item.id, item.width, item.height, item.phase is PendingMedia.Phase.Failed)
    }

    private var pendingRows = pendingMedia.map(::PendingRow)
    private val rules = ChatAutoScroll(listKeepsBottomEdge = true)
    private val geometry = ChatListGeometry()
    private var chat: Chat? = null
    private var delayedScroll: Job? = null
    private var scrollScheduled by mutableStateOf(false)
    private var isTouching by mutableStateOf(false)
    private var ownScrolls by mutableIntStateOf(0)
    private var closingLift: Job? = null

    /** Messages pushed up past the newest one, to look at the background. */
    internal val lift = ThreadLift()

    /** A scroll to the bottom that is under way, and the row it goes to. */
    private class BottomScroll(val rowId: String?)

    private var bottomScroll: BottomScroll? = null

    private val newestRowId: String?
        get() = pendingRows.lastOrNull()?.id ?: messages.lastOrNull()?.id

    /** False once the user scrolled up. New rows that aren't scrolled to yet don't change it. */
    var isAtBottom by mutableStateOf(true)
        private set

    /** Touching, dragging or flinging; not our own scrolls. */
    val isUserManipulating: Boolean
        get() = isTouching || (listState.isScrollInProgress && ownScrolls == 0)

    /** On the way to the bottom, or going there with the next frame. */
    val isScrollingToBottom: Boolean
        get() = scrollScheduled || ownScrolls > 0

    init {
        // Row 0 may be scrolled a little; the first layout settles that.
        if (listState.firstVisibleItemIndex > 0) {
            rules.restoreScrolledUp(now())
            isAtBottom = false
        }
    }

    /** Notices fingers on the list without getting in the way of scrolling and long presses. */
    val touchModifier: Modifier = Modifier.pointerInput(this) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            lift.measured(listState.layoutInfo)
            // Backward is toward the newest message.
            lift.touched(isAtBottom = !listState.canScrollBackward)
            isTouching = true
            try {
                do {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                } while (event.changes.any { it.pressed })
            } finally {
                isTouching = false
            }
        }
    }

    /** Runs while the list is on screen. */
    suspend fun followLayout(density: Density, scope: CoroutineScope) {
        // Pick up a scroll that was waiting when the list last went off screen.
        perform(rules.delayElapsed(now()), scope)
        snapshotFlow { listState.layoutInfo to isUserManipulating }.collect { (layout, manipulating) ->
            // A touch starts before what it scrolls, and ends after it.
            if (manipulating) perform(rules.setUserManipulating(true, now()), scope)
            lift.measured(layout)
            val height = layout.viewportEndOffset - layout.viewportStartOffset
            if (height > 0) {
                val rows = layout.visibleItemsInfo.map { item ->
                    ChatListGeometry.Row(
                        id = item.key.toString(),
                        index = item.index,
                        offset = (item.offset - layout.viewportStartOffset) / density.density,
                        height = item.size / density.density,
                    )
                }
                val grewBelowFold = geometry.update(
                    rows,
                    layout.totalItemsCount,
                    layout.mainAxisItemSpacing / density.density,
                )
                perform(
                    rules.geometryChanged(
                        contentHeight = geometry.contentHeight,
                        viewportHeight = height / density.density,
                        distanceFromBottom = geometry.distanceFromBottom,
                        now = now(),
                    ),
                    scope,
                )
                if (grewBelowFold) perform(rules.newInformationBelowFold(now()), scope)
            }
            if (!manipulating) perform(rules.setUserManipulating(false, now()), scope)
            isAtBottom = rules.isAtBottom
            if (!manipulating && lift.shouldClose(density.density)) closeLift(scope)
        }
    }

    private fun closeLift(scope: CoroutineScope) {
        if (closingLift?.isActive == true) return
        closingLift = scope.launch { lift.close(isStopped = { isUserManipulating }) }
    }

    fun menuChanged(isOpen: Boolean, scope: CoroutineScope) {
        perform(rules.setMenuOpen(isOpen, now()), scope)
    }

    /**
     * Runs [scroll], which goes to a message the user picked. The list then stays there as if they
     * had scrolled to it themselves.
     */
    suspend fun jump(scope: CoroutineScope, scroll: suspend () -> Unit) {
        delayedScroll?.cancel()
        delayedScroll = null
        rules.beginJump(now())
        isAtBottom = false
        ownScrolls++
        try {
            // First, because the scroll works out where to go from where the messages are.
            if (lift.close(isStopped = { isTouching })) scroll()
        } finally {
            ownScrolls--
            perform(rules.endJump(now()), scope)
        }
    }

    /** New messages, reactions and status lines: scroll if any of them is below the visible area. */
    fun contentChanged(
        newMessages: List<Message>,
        newPendingMedia: List<PendingMedia>,
        newChat: Chat?,
        currentUid: String,
        names: Map<String, String>,
        scope: CoroutineScope,
    ) {
        val newPendingRows = newPendingMedia.map(::PendingRow)
        val changed = ChatAutoScroll.changedIds(
            ReadReceiptLogic.withVisiblePlays(messages, currentUid),
            ReadReceiptLogic.withVisiblePlays(newMessages, currentUid),
            Message::id,
        ) +
            ChatAutoScroll.changedIds(pendingRows, newPendingRows, PendingRow::id) +
            statusChangedIds(newMessages, chat, newChat, currentUid, names)
        val oldNewestRowId = newestRowId
        messages = newMessages
        pendingRows = newPendingRows
        chat = newChat
        val orderedIds = newMessages.map { it.id } + newPendingRows.map { it.id }
        // With the messages pushed up, a new one can land in the empty space, in full view.
        val arrivedInSpace = lift.isOpen && newestRowId != oldNewestRowId
        if (arrivedInSpace || ChatAutoScroll.hasChangesBelowFold(changed, orderedIds, geometry.rowBelowFold)) {
            perform(rules.newInformationBelowFold(now()), scope)
        }
    }

    /**
     * Messages whose status line changed between two versions of the chat. Typing also changes the
     * chat but shows nothing new in the list. Only recent messages can show a status line.
     */
    private fun statusChangedIds(
        messages: List<Message>,
        oldChat: Chat?,
        newChat: Chat?,
        currentUid: String,
        names: Map<String, String>,
    ): List<String> {
        if (oldChat == null || newChat == null || oldChat == newChat) return emptyList()
        return messages.takeLast(50).filter { message ->
            ReadReceiptLogic.statusText(message, messages, oldChat, currentUid, names) !=
                ReadReceiptLogic.statusText(message, messages, newChat, currentUid, names)
        }.map { it.id }
    }

    private fun perform(action: ChatAutoScroll.Action, scope: CoroutineScope) {
        when (action) {
            ChatAutoScroll.Action.None -> Unit
            ChatAutoScroll.Action.ScrollNow -> scrollToBottom(scope)
            is ChatAutoScroll.Action.ScrollAt -> {
                // A newer moment (the user touched again) replaces the old one.
                delayedScroll?.cancel()
                delayedScroll = scope.launch {
                    delay(action.atMs - now())
                    delayedScroll = null
                    perform(rules.delayElapsed(now()), scope)
                }
            }
        }
    }

    /** Several requests before the next frame become one scroll. */
    private fun scrollToBottom(scope: CoroutineScope) {
        delayedScroll?.cancel()
        delayedScroll = null
        if (scrollScheduled) return
        scrollScheduled = true
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            try {
                // New rows have to be laid out first.
                withFrameNanos {}
            } finally {
                scrollScheduled = false
            }
            // The user may have grabbed the list in the meantime: hold it until they let go.
            if (isUserManipulating) rules.setUserManipulating(true, now())
            // Or picked a message to go to.
            if (rules.jumpInFlight || !rules.beginScrollToBottom()) return@launch
            val newestRowId = newestRowId
            // Already on the way there. A row that grows smoothly asks again with every frame, and
            // starting over each time would hold the scroll back until the row is done.
            if (bottomScroll?.let { it.rowId == newestRowId } == true) return@launch
            val scroll = BottomScroll(newestRowId)
            bottomScroll = scroll
            ownScrolls++
            try {
                coroutineScope {
                    launch { lift.close(isStopped = { isTouching }) }
                    listState.animateScrollToItem(0)
                }
            } finally {
                ownScrolls--
                if (bottomScroll === scroll) bottomScroll = null
            }
        }
    }

    private fun now(): Long = SystemClock.elapsedRealtime()
}

/** Keeps [controller] up to date. Put it next to the list, so it only runs while the list is shown. */
@Composable
fun ChatAutoScrollEffects(
    controller: ChatAutoScrollController,
    messages: List<Message>,
    pendingMedia: List<PendingMedia>,
    chat: Chat?,
    currentUid: String,
    names: Map<String, String>,
    menuOpen: Boolean,
) {
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    LaunchedEffect(controller, density) { controller.followLayout(density, scope) }
    LaunchedEffect(controller, menuOpen) { controller.menuChanged(menuOpen, scope) }
    LaunchedEffect(controller, messages, pendingMedia, chat) {
        controller.contentChanged(messages, pendingMedia, chat, currentUid, names, scope)
    }
}
