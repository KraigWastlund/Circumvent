package com.ktw.circumvent.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.VisibilityThreshold
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.LazyGridItemInfo
import androidx.compose.foundation.lazy.grid.LazyGridItemScope
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.input.pointer.positionChangedIgnoreConsumed
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.toOffset
import androidx.compose.ui.zIndex
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.moved
import com.ktw.circumvent.util.ReadReceiptLogic
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/** Not the chat's id alone: that is its row's key once it is unpinned. */
internal fun pinKey(chatId: String): String = "pin-$chatId"

/** The avatar's width in a grid column of this width. */
internal fun pinnedAvatarSize(columnWidth: Dp): Int = (columnWidth.value * 0.72f).coerceAtMost(96f).roundToInt()

/**
 * Moving a pinned chat to another place in the grid. The order changes while the finger moves;
 * [onReorder] saves it when the finger lifts.
 */
internal class PinnedChatsDrag(private val grid: LazyGridState, private val scope: CoroutineScope) {
    /** An order made here, until [saved] says something else. */
    private class Reordered(val saved: List<String>, val order: List<String>)

    var saved: List<String> = emptyList()
    var onReorder: (List<String>) -> Unit = {}

    /** The chat whose menu is open. */
    var menuChatId by mutableStateOf<String?>(null)

    /** The chat held or on its way to its place. */
    var chatId by mutableStateOf<String?>(null)
        private set

    /** Past a long press that only opens the menu. */
    var isMoving by mutableStateOf(false)
        private set
    private var isSettling by mutableStateOf(false)
    private var reordered by mutableStateOf<Reordered?>(null)

    /** Top left corner of the dragged tile, in the grid. */
    private var position by mutableStateOf(Offset.Zero)
    private var size = IntSize.Zero
    private var slop = 0f
    private val settle = Animatable(Offset.Zero, Offset.VectorConverter)
    private var settling: Job? = null

    fun order(saved: List<String>): List<String> = reordered?.takeIf { it.saved == saved }?.order ?: saved

    /** [saved] is new: an order from before must not come back with it. */
    fun forgetOldOrder() {
        if (reordered?.saved != saved) reordered = null
        // Unpinned or deleted elsewhere while held.
        if (chatId != null && chatId !in saved) cancel()
    }

    /** The pinned chat at this place in the grid. */
    fun chatAt(place: Offset): String? = tiles().firstOrNull { it.contains(place) }?.let(::idOf)

    fun start(id: String, touchSlop: Float) {
        val tile = tile(id) ?: return
        settling?.cancel()
        isSettling = false
        isMoving = false
        slop = touchSlop
        size = tile.size
        position = tile.offset.toOffset()
        chatId = id
    }

    fun dragBy(delta: Offset) {
        val id = chatId ?: return
        position += delta
        if (!isMoving) {
            val start = tile(id)?.offset?.toOffset() ?: return
            if ((position - start).getDistance() < slop) return
            isMoving = true
        }
        reorder()
    }

    /** False if the tile was only held, not moved. */
    fun end(): Boolean {
        // Cancelled meanwhile.
        val id = chatId ?: return true
        if (!isMoving) {
            chatId = null
            return false
        }
        val order = order(saved)
        if (order != saved) onReorder(order)
        settling = scope.launch {
            tile(id)?.let { settle.snapTo(position - it.offset.toOffset()) }
            isSettling = true
            isMoving = false
            settle.animateTo(Offset.Zero)
            isSettling = false
            chatId = null
        }
        return true
    }

    /** Puts everything back. */
    fun cancel() {
        settling?.cancel()
        isSettling = false
        reordered = null
        isMoving = false
        chatId = null
    }

    /** How far the tile is drawn from its place in the grid. */
    fun translation(id: String): Offset = when {
        id != chatId -> Offset.Zero
        isSettling -> settle.value
        isMoving -> tile(id)?.let { position - it.offset.toOffset() } ?: Offset.Zero
        else -> Offset.Zero
    }

    /** Called for each frame of a drag: scrolls while the tile is held over the top or bottom edge. */
    fun scrollAtEdge(maxStep: Float) {
        if (chatId == null) return
        val layout = grid.layoutInfo
        val above = position.y - layout.viewportStartOffset
        val below = position.y + size.height - layout.viewportEndOffset
        val hasMoreBelow = layout.visibleItemsInfo.lastOrNull()?.let { last ->
            tiles().any { it.key == last.key } &&
                (last.offset.y + last.size.height > layout.viewportEndOffset || last.key != pinKey(order(saved).last()))
        } ?: false
        val step = when {
            above < 0 -> above
            below > 0 && hasMoreBelow -> below
            else -> return
        }
        grid.dispatchRawDelta((step * 0.2f).coerceIn(-maxStep, maxStep))
        reorder()
    }

    /** Moves the chat to the place its tile's center is over. */
    private fun reorder() {
        val id = chatId ?: return
        val order = order(saved)
        val tiles = tiles()
        // Not before the grid has laid out the last change, or this one would undo it.
        val firstShown = tiles.firstOrNull()?.let { order.indexOf(idOf(it)) } ?: return
        if (firstShown < 0 || order.drop(firstShown).take(tiles.size) != tiles.map(::idOf)) return
        val center = position + Offset(size.width / 2f, size.height / 2f)
        val target = tiles.firstOrNull { it.contains(center) } ?: return
        val from = order.indexOf(id)
        val to = order.indexOf(idOf(target))
        if (from < 0 || from == to) return
        reordered = Reordered(saved, order.moved(from, to))
        // The grid would otherwise scroll along with its first tile when that one moves.
        grid.requestScrollToItem(grid.firstVisibleItemIndex, grid.firstVisibleItemScrollOffset)
    }

    private fun tiles(): List<LazyGridItemInfo> {
        val keys = order(saved).mapTo(HashSet()) { pinKey(it) }
        return grid.layoutInfo.visibleItemsInfo.filter { it.key in keys }
    }

    private fun tile(id: String): LazyGridItemInfo? =
        grid.layoutInfo.visibleItemsInfo.firstOrNull { it.key == pinKey(id) }

    private fun LazyGridItemInfo.contains(place: Offset): Boolean =
        IntRect(offset, size).contains(IntOffset(place.x.toInt(), place.y.toInt()))

    private fun idOf(tile: LazyGridItemInfo): String = (tile.key as String).removePrefix(pinKey(""))
}

@Composable
internal fun rememberPinnedChatsDrag(
    grid: LazyGridState,
    saved: List<String>,
    onReorder: (List<String>) -> Unit,
): PinnedChatsDrag {
    val scope = rememberCoroutineScope()
    val drag = remember(grid) { PinnedChatsDrag(grid, scope) }
    SideEffect {
        drag.saved = saved
        drag.onReorder = onReorder
    }
    LaunchedEffect(saved) { drag.forgetOldOrder() }
    val maxStep = with(LocalDensity.current) { 14.dp.toPx() }
    if (drag.isMoving) {
        LaunchedEffect(drag) {
            while (true) {
                withFrameNanos {}
                drag.scrollAtEdge(maxStep)
            }
        }
    }
    return drag
}

/**
 * For the grid: holding a tile opens its menu, and holding and moving it takes it along. Not on the
 * tiles, because one that is scrolled out of sight for a moment would lose the finger.
 */
internal fun Modifier.dragsPinnedChats(drag: PinnedChatsDrag, haptics: HapticFeedback): Modifier = pointerInput(drag) {
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        val chatId = drag.chatAt(down.position) ?: return@awaitEachGesture
        val letGo = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
            while (true) {
                // Last, to see whether the list took the finger to scroll.
                val change = awaitPointerEvent(PointerEventPass.Final).changes.singleOrNull { it.id == down.id }
                val isHolding = change != null && change.pressed && !(change.isConsumed && change.positionChangedIgnoreConsumed()) &&
                    (change.position - down.position).getDistance() < viewConfiguration.touchSlop
                if (!isHolding) break
            }
        }
        if (letGo != null) return@awaitEachGesture

        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        drag.start(chatId, viewConfiguration.touchSlop)
        var hasEnded = false
        try {
            while (!hasEnded) {
                // First, and consumed, so neither the list scrolls nor the tile opens its chat.
                val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id }
                // Consumed already: Android took the finger away, such as for a system gesture.
                if (change == null || change.isConsumed) break
                if (change.pressed) {
                    drag.dragBy(change.positionChange())
                } else {
                    hasEnded = true
                    if (!drag.end()) drag.menuChatId = chatId
                }
                change.consume()
            }
        } finally {
            if (!hasEnded) drag.cancel()
        }
    }
}

/** A pinned chat: its avatar with the name below. [dragsPinnedChats] on the grid has what holding it does. */
@Composable
internal fun LazyGridItemScope.PinnedChatTile(
    chat: Chat,
    title: String,
    session: SessionState,
    isOpen: Boolean,
    /** Of the avatar. */
    size: Int,
    drag: PinnedChatsDrag,
    onClick: () -> Unit,
    onUnpin: () -> Unit,
    onSetUnread: (Boolean) -> Unit,
    onDelete: () -> Unit,
) {
    val unread = ReadReceiptLogic.isUnread(chat, session.uid.orEmpty())
    val background = if (isOpen) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.background
    val isHeld = drag.chatId == chat.id
    val scale by animateFloatAsState(if (isHeld) 1.08f else 1f, label = "held")

    Box(
        Modifier
            // The finger moves the held tile, not the animation.
            .animateItem(placementSpec = if (isHeld) null else PLACEMENT)
            .zIndex(if (isHeld) 1f else 0f)
            .graphicsLayer {
                val offset = drag.translation(chat.id)
                translationX = offset.x
                translationY = offset.y
            },
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.dp))
                .then(if (isOpen) Modifier.background(background).semantics { selected = true } else Modifier)
                .clickable(onClick = onClick)
                .semantics {
                    onLongClick("Chat options") {
                        drag.menuChatId = chat.id
                        true
                    }
                    customActions = moveActions(chat.id, drag)
                }
                .padding(horizontal = 4.dp, vertical = 8.dp)
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Box {
                ChatAvatar(chat, title, session, background, size)
                if (unread) PinnedUnreadBadge(session.unreadCount(chat), size, background)
            }
            Text(
                title,
                style = when {
                    size >= 80 -> MaterialTheme.typography.bodyMedium
                    size >= 58 -> MaterialTheme.typography.bodySmall
                    else -> MaterialTheme.typography.labelSmall
                },
                fontWeight = if (unread) FontWeight.Bold else FontWeight.Normal,
                textAlign = TextAlign.Center,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        ChatMenu(
            chat = chat,
            isOpen = drag.menuChatId == chat.id,
            unread = unread,
            isPinned = true,
            onDismiss = { drag.menuChatId = null },
            onSetPinned = { onUnpin() },
            onSetUnread = onSetUnread,
            onDelete = onDelete,
        )
    }
}

/**
 * On the avatar's top right corner: how many messages are unread, or a dot when there is no count.
 * A number reaches a little past the avatar, but stays within the tile, which would cut it off.
 */
@Composable
private fun BoxScope.PinnedUnreadBadge(count: Int, avatarSize: Int, background: Color) {
    val label = ReadReceiptLogic.unreadBadgeLabel(count)
    val color = MaterialTheme.colorScheme.primary
    if (count <= 0) {
        Box(
            Modifier
                .align(Alignment.TopEnd)
                .size((avatarSize * 0.27f).dp)
                .background(background, CircleShape)
                .padding(2.dp)
                .background(color, CircleShape)
                .semantics { contentDescription = label },
        )
        return
    }
    val height = (avatarSize * 0.3f).coerceIn(18f, 26f)
    // Sized to the badge, whatever the phone's text size is.
    val fontSize = with(LocalDensity.current) { (height * 0.64f).dp.toSp() }
    Box(
        Modifier
            .align(Alignment.TopEnd)
            .offset(x = 5.dp, y = (-4).dp)
            // A ring in the list's color, as around the dot.
            .background(background, CircleShape)
            .padding(2.dp)
            .background(color, CircleShape)
            .height(height.dp)
            .widthIn(min = height.dp)
            .padding(horizontal = (height * 0.24f).dp)
            .clearAndSetSemantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            ReadReceiptLogic.unreadBadgeText(count),
            color = MaterialTheme.colorScheme.onPrimary,
            fontSize = fontSize,
            lineHeight = fontSize,
            letterSpacing = 0.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            softWrap = false,
        )
    }
}

/** For TalkBack, in place of dragging. */
private fun moveActions(chatId: String, drag: PinnedChatsDrag): List<CustomAccessibilityAction> {
    fun move(label: String, by: Int) = CustomAccessibilityAction(label) {
        val from = drag.saved.indexOf(chatId)
        val to = from + by
        val canMove = from >= 0 && to in drag.saved.indices
        if (canMove) drag.onReorder(drag.saved.moved(from, to))
        canMove
    }
    return listOf(move("Move earlier", -1), move("Move later", 1))
}

private val PLACEMENT = spring(
    stiffness = Spring.StiffnessMediumLow,
    visibilityThreshold = IntOffset.VisibilityThreshold,
)
