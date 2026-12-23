package com.ktw.circumvent.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.BackHandler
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
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.TextFields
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
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreInterceptKeyBeforeSoftKeyboard
import androidx.compose.ui.input.key.type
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
 * Long-press menu next to the pressed message. Everything but that message is dimmed.
 *
 * @param target Null until the message's place is known, so the menu doesn't flash elsewhere.
 * @param canReact False hides the reactions: nobody can react in a chat with someone you blocked.
 * @param reactionCounts How often the user added each reaction: the most used come first.
 * @param copyableText Null hides Copy and Select Text.
 * @param onEdit Null hides Edit: only your own text messages have it.
 * @param onDelete Null hides Delete: only your own messages have it.
 * @param onReport Null hides Report: only other people's messages have it.
 */
@Composable
internal fun MessageMenuOverlay(
    target: MessageMenuTarget?,
    outgoing: Boolean,
    canReact: Boolean,
    current: Tapback?,
    reactionCounts: Map<Tapback, Int>,
    onPick: (Tapback) -> Unit,
    onMore: () -> Unit,
    copyableText: String?,
    onSelectText: (String) -> Unit,
    onEdit: (() -> Unit)?,
    onDelete: (() -> Unit)?,
    onReport: (() -> Unit)?,
    onDismiss: () -> Unit,
) {
    BackHandler(onBack = onDismiss)
    if (target == null) return
    val context = LocalContext.current
    var overlayPosition by remember { mutableStateOf(Offset.Zero) }
    val bounds = target.bounds?.translate(-overlayPosition)
    val outline = MaterialTheme.colorScheme.primary
    Box(
        Modifier
            .fillMaxSize()
            .onGloballyPositioned { overlayPosition = it.positionInRoot() }
            .semantics { paneTitle = "Message options" }
            .pointerInput(onDismiss) { detectTapGestures { onDismiss() } }
            .drawBehind {
                val scrim = Path().apply { addRect(Rect(Offset.Zero, size)) }
                if (bounds == null) {
                    drawPath(scrim, Color.Black.copy(alpha = 0.35f))
                    return@drawBehind
                }
                val hole = Path().apply {
                    addRoundRect(RoundRect(bounds.inflate(4.dp.toPx()), CornerRadius(20.dp.toPx())))
                }
                scrim.addPath(hole)
                scrim.fillType = PathFillType.EvenOdd
                drawPath(scrim, Color.Black.copy(alpha = 0.35f))
                drawPath(hole, outline, style = Stroke(2.dp.toPx()))
            },
    ) {
        NextToMessage(bounds, outgoing) {
            // Scrolls when large text needs more height than there is.
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                horizontalAlignment = if (outgoing) Alignment.End else Alignment.Start,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (canReact) Reactions(current, reactionCounts, onPick, onMore)
                if (copyableText != null || onEdit != null || onDelete != null || onReport != null) {
                    Surface(shape = RoundedCornerShape(18.dp), shadowElevation = 4.dp) {
                        // As wide as the longest action, so every row can be tapped all across.
                        Column(Modifier.width(IntrinsicSize.Max).padding(vertical = 4.dp)) {
                            if (copyableText != null) {
                                MenuAction("Copy", Icons.Filled.ContentCopy) {
                                    copyMessageText(context, copyableText)
                                    onDismiss()
                                }
                                MenuAction("Select Text", Icons.Filled.TextFields) { onSelectText(copyableText) }
                            }
                            if (onEdit != null) MenuAction("Edit", Icons.Filled.Edit, onClick = onEdit)
                            if (onDelete != null) {
                                MenuAction(
                                    "Delete",
                                    Icons.Filled.Delete,
                                    color = MaterialTheme.colorScheme.error,
                                    onClick = onDelete,
                                )
                            }
                            if (onReport != null) MenuAction("Report", Icons.Outlined.Feedback, onClick = onReport)
                        }
                    }
                }
            }
        }
    }
}

/** Fills the screen and puts [content] next to the message, clear of the bars and keyboard. */
@Composable
private fun NextToMessage(message: Rect?, outgoing: Boolean, content: @Composable () -> Unit) {
    val insets = WindowInsets.safeDrawing
    Layout(content, Modifier.fillMaxSize()) { measurables, constraints ->
        val width = constraints.maxWidth
        val height = constraints.maxHeight
        val margin = MenuMargin.roundToPx()
        val area = MessageMenuPlacement.Box(
            left = insets.getLeft(this, layoutDirection) + margin,
            top = insets.getTop(this) + margin,
            right = width - insets.getRight(this, layoutDirection) - margin,
            bottom = height - insets.getBottom(this) - margin,
        )
        val menu = measurables.single().measure(
            Constraints(
                maxWidth = (area.right - area.left).coerceAtLeast(0),
                maxHeight = (area.bottom - area.top).coerceAtLeast(0),
            ),
        )
        val origin = MessageMenuPlacement.origin(
            menuWidth = menu.width,
            menuHeight = menu.height,
            message = message?.let {
                MessageMenuPlacement.Box(
                    it.left.roundToInt(),
                    it.top.roundToInt(),
                    it.right.roundToInt(),
                    it.bottom.roundToInt(),
                )
            },
            area = area,
            gap = MenuGap.roundToPx(),
            // Own messages are at the end of the row, which is the left in a right-to-left language.
            alignsRight = outgoing == (layoutDirection == LayoutDirection.Ltr),
        )
        layout(width, height) { menu.place(origin.x, origin.y) }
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
