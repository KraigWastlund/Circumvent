package com.ktw.circumvent.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.BookmarkRemove
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.outlined.BookmarkAdd
import androidx.compose.material.icons.outlined.Feedback
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreInterceptKeyBeforeSoftKeyboard
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.util.MessageMenuPlacement
import com.ktw.circumvent.util.TapbackLogic
import kotlin.math.roundToInt

/** Kept free between the menu and the edges of the screen. */
private val MenuMargin = 12.dp

/** Between the message and the menu. */
private val MenuGap = 10.dp

/**
 * Where the message with the open menu is.
 *
 * @property bounds Its visible part, in the root's coordinates; null once it is scrolled away.
 */
internal data class MessageMenuTarget(val bounds: Rect?)

/**
 * Marks what the long-press menu highlights and opens next to. Reports where that is as long as
 * [menuOpen] is true.
 */
internal fun Modifier.messageMenuTarget(menuOpen: Boolean, onTarget: (MessageMenuTarget) -> Unit): Modifier =
    if (!menuOpen) {
        this
    } else {
        composed {
            DisposableEffect(Unit) { onDispose { onTarget(MessageMenuTarget(null)) } }
            onGloballyPositioned { onTarget(MessageMenuTarget(it.boundsInRoot().takeUnless(Rect::isEmpty))) }
        }
    }

/** Keeps TalkBack in the menu while it is open. */
internal fun Modifier.behindMessageMenu(menuOpen: Boolean): Modifier =
    if (menuOpen) clearAndSetSemantics {} else this

/** Takes Back before the keyboard does, so one press closes the menu while typing. */
internal fun Modifier.closesMenuOnBack(enabled: Boolean, onClose: () -> Unit): Modifier =
    onPreInterceptKeyBeforeSoftKeyboard { event ->
        if (!enabled || event.key != Key.Back) return@onPreInterceptKeyBeforeSoftKeyboard false
        if (event.type == KeyEventType.KeyUp) onClose()
        true
    }

/**
 * What the long-press menu offers for one message.
 *
 * @property canReact False hides the reactions: nobody can react in a chat with someone you blocked.
 * @property reactionCounts How often the user added each reaction: the most used come first.
 * @property copyableText Null hides Copy and Select Text.
 * @property onBookmark Adds or removes the bookmark. Null hides it: the server doesn't have the message yet.
 * @property onEdit Null hides Edit: only your own text messages have it.
 * @property onDelete Null hides Delete: only your own messages have it.
 * @property onReport Null hides Report: only other people's messages have it.
 */
internal class MessageMenu(
    val outgoing: Boolean,
    val canReact: Boolean,
    val current: Tapback?,
    val reactionCounts: Map<Tapback, Int>,
    val onPick: (Tapback) -> Unit,
    val onMore: () -> Unit,
    val copyableText: String?,
    val onSelectText: (String) -> Unit,
    val isBookmarked: Boolean,
    val onBookmark: (() -> Unit)?,
    val onEdit: (() -> Unit)?,
    val onDelete: (() -> Unit)?,
    val onReport: (() -> Unit)?,
    val onDismiss: () -> Unit,
)

/** The menu as it was last open. It closes looking like this, whatever happens to the message. */
private class LastOpenMenu {
    var menu: MessageMenu? = null
    var bounds: Rect? = null
}

/**
 * Long-press menu next to the pressed message. Everything but that message is dimmed. The dimming
 * fades, and the menu grows out of the message and shrinks back into it. With animations turned
 * off on the phone, it comes and goes at once.
 *
 * Keep this in place while no menu is open, or it can't animate away.
 *
 * @param menu Null closes the menu.
 * @param target Null until the message's place is known, so the menu doesn't flash elsewhere.
 */
@Composable
internal fun MessageMenuOverlay(menu: MessageMenu?, target: MessageMenuTarget?) {
    if (menu != null) BackHandler(onBack = menu.onDismiss)
    val isOpen = menu != null && target != null
    val progress = remember { Animatable(0f) }
    LaunchedEffect(isOpen) {
        if (isOpen) {
            progress.animateTo(1f, spring(dampingRatio = 0.8f, stiffness = 450f))
        } else {
            progress.animateTo(0f, tween(durationMillis = 200, easing = LinearOutSlowInEasing))
        }
    }
    val lastOpen = remember { LastOpenMenu() }
    if (menu != null && target != null) {
        lastOpen.menu = menu
        lastOpen.bounds = target.bounds
    }
    val isClosing by remember { derivedStateOf { progress.value > 0f } }
    if (!isOpen && !isClosing) return
    lastOpen.menu?.let { MenuOnScrim(it, lastOpen.bounds, isOpen, progress = { progress.value }) }
}

/**
 * @param messageBounds The visible part of the message, in the root's coordinates.
 * @param isOpen False while it closes: it then no longer reacts to anything.
 * @param progress 0 is gone and 1 is fully there; goes slightly over 1 on the way.
 */
@Composable
private fun MenuOnScrim(menu: MessageMenu, messageBounds: Rect?, isOpen: Boolean, progress: () -> Float) {
    val context = LocalContext.current
    var overlayPosition by remember { mutableStateOf(Offset.Zero) }
    val bounds = messageBounds?.translate(-overlayPosition)
    val outline = MaterialTheme.colorScheme.primary
    Box(
        Modifier
            .fillMaxSize()
            .onGloballyPositioned { overlayPosition = it.positionInRoot() }
            .then(
                if (isOpen) {
                    Modifier
                        .semantics { paneTitle = "Message options" }
                        .pointerInput(menu.onDismiss) { detectTapGestures { menu.onDismiss() } }
                } else {
                    // Touches next to the menu already go to the thread.
                    Modifier.clearAndSetSemantics {}
                },
            )
            .drawBehind {
                val shown = progress().coerceIn(0f, 1f)
                val dimming = Color.Black.copy(alpha = 0.35f * shown)
                val scrim = Path().apply { addRect(Rect(Offset.Zero, size)) }
                if (bounds == null) {
                    drawPath(scrim, dimming)
                    return@drawBehind
                }
                val hole = Path().apply {
                    addRoundRect(RoundRect(bounds.inflate(4.dp.toPx()), CornerRadius(20.dp.toPx())))
                }
                scrim.addPath(hole)
                scrim.fillType = PathFillType.EvenOdd
                drawPath(scrim, dimming)
                drawPath(hole, outline, alpha = shown, style = Stroke(2.dp.toPx()))
            },
    ) {
        NextToMessage(bounds, menu.outgoing, isOpen, progress) {
            // Scrolls when large text needs more height than there is.
            Column(
                Modifier
                    .then(if (isOpen) Modifier else Modifier.ignoresTouches())
                    .verticalScroll(rememberScrollState()),
                horizontalAlignment = if (menu.outgoing) Alignment.End else Alignment.Start,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (menu.canReact) Reactions(menu.current, menu.reactionCounts, menu.onPick, menu.onMore)
                MenuActions(menu, context)
            }
        }
    }
}

/** So a second tap on a closing menu doesn't do something twice. */
private fun Modifier.ignoresTouches(): Modifier = pointerInput(Unit) {
    awaitPointerEventScope {
        while (true) awaitPointerEvent(PointerEventPass.Initial).changes.forEach { it.consume() }
    }
}

@Composable
private fun MenuActions(menu: MessageMenu, context: Context) {
    val actions = listOf(menu.copyableText, menu.onBookmark, menu.onEdit, menu.onDelete, menu.onReport)
    if (actions.all { it == null }) return
    Surface(shape = RoundedCornerShape(18.dp), shadowElevation = 4.dp) {
        // As wide as the longest action, so every row can be tapped all across.
        Column(Modifier.width(IntrinsicSize.Max).padding(vertical = 4.dp)) {
            if (menu.copyableText != null) {
                MenuAction("Copy", Icons.Filled.ContentCopy) {
                    copyMessageText(context, menu.copyableText)
                    menu.onDismiss()
                }
                MenuAction("Select Text", Icons.Filled.TextFields) { menu.onSelectText(menu.copyableText) }
            }
            if (menu.onBookmark != null) {
                MenuAction(
                    if (menu.isBookmarked) "Remove Bookmark" else "Bookmark",
                    if (menu.isBookmarked) Icons.Filled.BookmarkRemove else Icons.Outlined.BookmarkAdd,
                    onClick = menu.onBookmark,
                )
            }
            if (menu.onEdit != null) MenuAction("Edit", Icons.Filled.Edit, onClick = menu.onEdit)
            if (menu.onDelete != null) {
                MenuAction(
                    "Delete",
                    Icons.Filled.Delete,
                    color = MaterialTheme.colorScheme.error,
                    onClick = menu.onDelete,
                )
            }
            if (menu.onReport != null) MenuAction("Report", Icons.Outlined.Feedback, onClick = menu.onReport)
        }
    }
}

/** The part of the screen the menu may use. */
private class MenuArea(var box: MessageMenuPlacement.Box? = null)

/**
 * Fills the screen and puts [content] next to the message, clear of the bars and keyboard. While
 * it closes it stays where it is, even if the keyboard comes or goes.
 */
@Composable
private fun NextToMessage(
    message: Rect?,
    outgoing: Boolean,
    isOpen: Boolean,
    progress: () -> Float,
    content: @Composable () -> Unit,
) {
    val insets = WindowInsets.safeDrawing
    val lastArea = remember { MenuArea() }
    Layout(content, Modifier.fillMaxSize()) { measurables, constraints ->
        val width = constraints.maxWidth
        val height = constraints.maxHeight
        val margin = MenuMargin.roundToPx()
        val area = lastArea.box?.takeUnless { isOpen } ?: MessageMenuPlacement.Box(
            left = insets.getLeft(this, layoutDirection) + margin,
            top = insets.getTop(this) + margin,
            right = width - insets.getRight(this, layoutDirection) - margin,
            bottom = height - insets.getBottom(this) - margin,
        ).also { lastArea.box = it }
        val menu = measurables.single().measure(
            Constraints(
                maxWidth = (area.right - area.left).coerceAtLeast(0),
                maxHeight = (area.bottom - area.top).coerceAtLeast(0),
            ),
        )
        val messageBox = message?.let {
            MessageMenuPlacement.Box(
                it.left.roundToInt(),
                it.top.roundToInt(),
                it.right.roundToInt(),
                it.bottom.roundToInt(),
            )
        }
        // Own messages are at the end of the row, which is the left in a right-to-left language.
        val alignsRight = outgoing == (layoutDirection == LayoutDirection.Ltr)
        val origin = MessageMenuPlacement.origin(
            menuWidth = menu.width,
            menuHeight = menu.height,
            message = messageBox,
            area = area,
            gap = MenuGap.roundToPx(),
            alignsRight = alignsRight,
        )
        val anchor = MessageMenuPlacement.growthAnchor(menu.width, menu.height, origin, messageBox, alignsRight)
        layout(width, height) {
            menu.placeWithLayer(origin.x, origin.y) {
                val shown = progress()
                scaleX = 0.6f + 0.4f * shown
                scaleY = scaleX
                alpha = shown.coerceIn(0f, 1f)
                transformOrigin = TransformOrigin(anchor.x, anchor.y)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Reactions(
    current: Tapback?,
    counts: Map<Tapback, Int>,
    onPick: (Tapback) -> Unit,
    onMore: () -> Unit,
) {
    val choices = TapbackLogic.menuChoices(current, counts)
    Surface(shape = RoundedCornerShape(28.dp), shadowElevation = 4.dp) {
        // Two rows, so all of them fit on a narrow phone; more rows if the text is very large.
        FlowRow(
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 8.dp),
            maxItemsInEachRow = (choices.size + 2) / 2,
        ) {
            choices.forEach { tapback ->
                val selected = tapback == current
                Box(
                    Modifier
                        .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                        .clip(CircleShape)
                        .background(
                            if (selected) MaterialTheme.colorScheme.primary.copy(alpha = 0.25f) else Color.Transparent,
                        )
                        .selectable(selected, role = Role.Button) { onPick(tapback) },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(tapback.emoji, fontSize = 28.sp)
                }
            }
            Box(
                Modifier
                    .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                    .clip(CircleShape)
                    .clickable(role = Role.Button, onClick = onMore),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Add, contentDescription = "More reactions")
            }
        }
    }
}

@Composable
private fun MenuAction(
    title: String,
    icon: ImageVector,
    color: Color = LocalContentColor.current,
    onClick: () -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = 48.dp)
            .padding(horizontal = 18.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = color)
        Text(title, color = color, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold)
    }
}

/** "Select Text" from the menu: the message with selection handles, so part of it can be copied. */
@Composable
internal fun SelectMessageTextDialog(text: String, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Select Text") },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    "Press and hold a word, then drag to choose what to copy.",
                    style = MaterialTheme.typography.bodySmall,
                )
                SelectionContainer {
                    Text(
                        text,
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("Done") } },
    )
}

private fun copyMessageText(context: Context, text: String) {
    val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return
    clipboard.setPrimaryClip(ClipData.newPlainText("Message", text))
    // Android 13 and newer show what was copied themselves.
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
        Toast.makeText(context, "Copied", Toast.LENGTH_SHORT).show()
    }
}
