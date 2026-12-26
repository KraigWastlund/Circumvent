package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridItemSpanScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.outlined.Bookmarks
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.MarkChatRead
import androidx.compose.material.icons.outlined.MarkChatUnread
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxState
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.Measured
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.blue
import androidx.core.graphics.green
import androidx.core.graphics.red
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.ChatListRowLogic
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.RelativeTimestamp
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.UnreadSpan
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatListScreen(
    session: SessionState,
    titleFor: (Chat) -> String,
    onOpenChat: (String) -> Unit,
    onAnswerInvite: (GroupInvite, Boolean) -> Unit,
    onNewChat: () -> Unit,
    onSettings: () -> Unit,
    onRefresh: () -> Unit,
    onBookmarks: () -> Unit,
    onSetUnread: (chatId: String, unread: Boolean) -> Unit,
    onSetPinned: (chatId: String, pinned: Boolean) -> Unit,
    /** Takes the chats in the grid in their new order. */
    onReorderPins: (List<String>) -> Unit,
    /** Counts these unread messages for the grid while the list is on screen. */
    onFollowUnread: suspend (Flow<Set<UnreadSpan>>) -> Unit,
    /** Takes the chat off this person's list until its next message. */
    onDelete: (chatId: String) -> Unit,
    onUndoDelete: (chatId: String) -> Unit,
    /** The chat open beside the list, which is highlighted. */
    openChatId: String? = null,
) {
    val gridState = rememberLazyGridState()
    val pins = rememberPinnedChatsDrag(gridState, session.pinnedChats.map { it.id }, onReorderPins)
    // Not the open chat: each message in it is unread for a moment, until it is marked read.
    val unreadSpans by rememberUpdatedState(
        session.pinnedChats.filter { it.id != openChatId }
            .mapNotNullTo(HashSet()) { ReadReceiptLogic.unreadSpan(it, session.uid.orEmpty()) },
    )
    LaunchedEffect(session.uid) { onFollowUnread(snapshotFlow { unreadSpans }) }
    // The list otherwise stays with the row that was first, so a chat moving up to the top, such as
    // the one being written in beside the list, would go out of sight.
    remember(session.invites.map { it.chatId }, session.pinnedChats.map { it.id }, session.unpinnedChats.map { it.id }) {
        Snapshot.withoutReadObservation {
            val isAtTop = gridState.firstVisibleItemIndex == 0 && gridState.firstVisibleItemScrollOffset == 0
            if (isAtTop) gridState.requestScrollToItem(0)
        }
    }
    val haptics = LocalHapticFeedback.current
    val snackbars = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val delete = { chatId: String ->
        onDelete(chatId)
        // Only the latest one can be undone; an earlier message would hold this one up.
        snackbars.currentSnackbarData?.dismiss()
        scope.launch {
            val result = snackbars.showSnackbar(
                "Chat deleted. A new message brings it back.",
                actionLabel = "Undo",
                duration = SnackbarDuration.Short,
            )
            if (result == SnackbarResult.ActionPerformed) onUndoDelete(chatId)
        }
        Unit
    }
    Scaffold(
        snackbarHost = { SnackbarHost(snackbars) },
        topBar = {
            TopAppBar(
                title = { Text("Chats") },
                navigationIcon = {
                    IconButton(onClick = onSettings) {
                        Icon(Icons.Filled.Settings, contentDescription = "Settings")
                    }
                },
                actions = {
                    IconButton(onClick = onBookmarks) {
                        Icon(Icons.Outlined.Bookmarks, contentDescription = "Bookmarks")
                    }
                    IconButton(onClick = onNewChat) {
                        Icon(Icons.Filled.Edit, contentDescription = "New chat")
                    }
                },
            )
        },
    ) { innerPadding ->
        Column(Modifier.fillMaxSize().padding(innerPadding)) {
            val status = session.chatListStatus
            if (status == ChatListStatus.LIST && session.chatsError != null) RefreshFailedBanner()
            PullToRefreshBox(
                isRefreshing = session.isRefreshing,
                onRefresh = onRefresh,
                modifier = Modifier.fillMaxSize(),
            ) {
                // Also a list without chats, because only something that scrolls can be pulled down.
                BoxWithConstraints {
                val viewportHeight = maxHeight
                val columns = session.pins.columns
                val avatarSize = pinnedAvatarSize(maxWidth / columns)
                val pinnedChats = session.pinnedChats.associateBy { it.id }
                val pinnedOrder = pins.order(session.pinnedChats.map { it.id })
                // The pinned chats use the columns; everything else is as wide as the list.
                val fullWidth: LazyGridItemSpanScope.() -> GridItemSpan = { GridItemSpan(maxLineSpan) }
                LazyVerticalGrid(
                    columns = GridCells.Fixed(columns),
                    modifier = Modifier.fillMaxSize().dragsPinnedChats(pins, haptics),
                    state = gridState,
                ) {
                    // First, because the invite it is about can be gone, leaving an empty list.
                    session.inviteError?.let { error ->
                        item(span = fullWidth) {
                            Text(
                                error,
                                color = MaterialTheme.colorScheme.error,
                                modifier = Modifier
                                    .padding(horizontal = 16.dp, vertical = 8.dp)
                                    .semantics { liveRegion = LiveRegionMode.Polite },
                            )
                        }
                    }
                    if (status != ChatListStatus.LIST) {
                        item(span = fullWidth) {
                            Box(Modifier.fillMaxWidth().height(viewportHeight), contentAlignment = Alignment.Center) {
                                NoChats(status, session.chatsError, onRefresh)
                            }
                        }
                    }
                    items(session.invites, key = { "invite-${it.chatId}" }, span = { fullWidth() }) { invite ->
                        InviteRow(
                            invite = invite,
                            enabled = session.answeringInvite == null,
                            onAnswer = { accept -> onAnswerInvite(invite, accept) },
                        )
                    }
                    items(pinnedOrder, key = ::pinKey) { chatId ->
                        val chat = pinnedChats.getValue(chatId)
                        PinnedChatTile(
                            chat = chat,
                            title = titleFor(chat),
                            session = session,
                            isOpen = chatId == openChatId,
                            size = avatarSize,
                            drag = pins,
                            onClick = { onOpenChat(chatId) },
                            onUnpin = { onSetPinned(chatId, false) },
                            onSetUnread = { unread -> onSetUnread(chatId, unread) },
                            onDelete = { delete(chatId) },
                        )
                    }
                    items(session.unpinnedChats, key = { it.id }, span = { fullWidth() }) { chat ->
                        SwipeToDelete(onDelete = { delete(chat.id) }) {
                            ChatRow(
                                chat = chat,
                                title = titleFor(chat),
                                session = session,
                                isOpen = chat.id == openChatId,
                                onClick = { onOpenChat(chat.id) },
                                onSetPinned = { pinned -> onSetPinned(chat.id, pinned) },
                                onSetUnread = { unread -> onSetUnread(chat.id, unread) },
                                onDelete = { delete(chat.id) },
                            )
                        }
                    }
                }
                }
            }
        }
    }
}

@Composable
private fun NoChats(status: ChatListStatus, error: String?, onRetry: () -> Unit) {
    when (status) {
        ChatListStatus.LOADING -> LoadingMessage("Loading chats…")
        ChatListStatus.FAILED -> LoadFailedMessage(
            title = "Couldn't load chats",
            detail = "Pull down to try again. The app will also keep retrying on its own.\n\n${error.orEmpty()}",
            onRetry = onRetry,
        )
        else -> CenteredMessage("No chats yet", "Start a conversation with a family member's phone number.")
    }
}

/** Shown above chats that may be out of date. */
@Composable
private fun RefreshFailedBanner() {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            Icons.Filled.Warning,
            contentDescription = null,
            modifier = Modifier.size(16.dp),
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Text(
            "Couldn't refresh chats. Retrying…",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(start = 8.dp),
        )
    }
}

/** "Kraig invited you to “Family”", with Join and Decline. */
@Composable
private fun InviteRow(invite: GroupInvite, enabled: Boolean, onAnswer: (Boolean) -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp)) {
        Text(invite.message, style = MaterialTheme.typography.titleMedium)
        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Button(onClick = { onAnswer(true) }, enabled = enabled) { Text("Join") }
            TextButton(onClick = { onAnswer(false) }, enabled = enabled) { Text("Decline") }
        }
    }
}

private const val ROW_AVATAR_SIZE = 54

/** From here on (the largest text size before Android 14) the time gets its own line. */
private const val LARGE_FONT_SCALE = 1.3f

/** Part of the row's width a slow swipe has to cover to delete the chat. */
private const val DELETE_SWIPE_FRACTION = 0.4f

/** How long a swiped row may take to leave the list before it slides back. */
private const val DELETED_ROW_TIMEOUT_MS = 1_000L

/** Swiping the row toward the start uncovers a red Delete, and all the way deletes. */
@Composable
private fun SwipeToDelete(onDelete: () -> Unit, row: @Composable () -> Unit) {
    // Not rememberSwipeToDismissBoxState: the list would save that for the chat, which would come
    // back swiped away.
    val state = remember {
        SwipeToDismissBoxState(SwipeToDismissBoxValue.Settled) { width -> width * DELETE_SWIPE_FRACTION }
    }
    val scope = rememberCoroutineScope()
    SwipeToDismissBox(
        state = state,
        enableDismissFromStartToEnd = false,
        backgroundContent = {
            if (state.dismissDirection == SwipeToDismissBoxValue.EndToStart) {
                Row(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(MaterialTheme.colorScheme.error)
                        .padding(horizontal = 20.dp)
                        // TalkBack has Delete in the chat's menu.
                        .clearAndSetSemantics {},
                    horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Outlined.Delete, contentDescription = null, tint = MaterialTheme.colorScheme.onError)
                    Text("Delete", color = MaterialTheme.colorScheme.onError)
                }
            }
        },
        onDismiss = {
            onDelete()
            // Ends with the row, unless a message arrived just now and it stays.
            scope.launch {
                delay(DELETED_ROW_TIMEOUT_MS)
                state.reset()
            }
        },
    ) {
        Box(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background)) { row() }
    }
}

@Composable
private fun ChatRow(
    chat: Chat,
    title: String,
    session: SessionState,
    isOpen: Boolean,
    onClick: () -> Unit,
    onSetPinned: (Boolean) -> Unit,
    onSetUnread: (Boolean) -> Unit,
    onDelete: () -> Unit,
) {
    val background = if (isOpen) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.background
    val currentUid = session.uid.orEmpty()
    val unread = ReadReceiptLogic.isUnread(chat, currentUid)
    val muted = chat.isMutedBy(currentUid)
    var isMenuOpen by remember { mutableStateOf(false) }
    Box {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .then(if (isOpen) Modifier.background(background).semantics { selected = true } else Modifier)
            .combinedClickable(
                onClick = onClick,
                onLongClickLabel = "Chat options",
                onLongClick = { isMenuOpen = true },
            )
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ChatAvatar(chat, title, session, background)
        Column(
            modifier = Modifier.padding(start = 14.dp).weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (LocalDensity.current.fontScale >= LARGE_FONT_SCALE) {
                // Large text: the name gets the full width, with the time below it.
                RowTitle(title, unread, maxLines = 4)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (muted) MutedIcon(Modifier.alignBy(::iconBaseline))
                    RowTime(chat, unread, maxLines = 2, modifier = Modifier.alignByBaseline())
                }
            } else {
                Row(Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier.weight(1f).alignByBaseline(),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        RowTitle(title, unread, maxLines = 2, Modifier.weight(1f, fill = false).alignByBaseline())
                        if (muted) MutedIcon(Modifier.alignBy(::iconBaseline))
                    }
                    RowTime(chat, unread, maxLines = 1, Modifier.padding(start = 10.dp).alignByBaseline())
                }
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    preview(chat, session, background.toArgb()),
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = if (unread) FontWeight.Medium else FontWeight.Normal,
                    color = if (unread) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (unread) {
                    Box(
                        modifier = Modifier
                            .padding(start = 8.dp)
                            .size(12.dp)
                            .background(MaterialTheme.colorScheme.primary, CircleShape)
                            .semantics { contentDescription = "Unread" },
                    )
                }
            }
        }
    }
    ChatMenu(
        chat = chat,
        isOpen = isMenuOpen,
        unread = unread,
        isPinned = false,
        onDismiss = { isMenuOpen = false },
        onSetPinned = onSetPinned,
        onSetUnread = onSetUnread,
        onDelete = onDelete,
        offset = DpOffset(16.dp, 0.dp),
    )
    }
}

/** What a long press on a chat offers, in the list and in the grid above it. */
@Composable
internal fun ChatMenu(
    chat: Chat,
    isOpen: Boolean,
    unread: Boolean,
    isPinned: Boolean,
    onDismiss: () -> Unit,
    onSetPinned: (Boolean) -> Unit,
    onSetUnread: (Boolean) -> Unit,
    onDelete: () -> Unit,
    offset: DpOffset = DpOffset.Zero,
) {
    DropdownMenu(expanded = isOpen, onDismissRequest = onDismiss, offset = offset) {
        DropdownMenuItem(
            text = { Text(if (isPinned) "Unpin" else "Pin") },
            leadingIcon = {
                Icon(if (isPinned) Icons.Filled.PushPin else Icons.Outlined.PushPin, contentDescription = null)
            },
            onClick = {
                onDismiss()
                onSetPinned(!isPinned)
            },
        )
        // A chat without messages has nothing to be unread.
        if (chat.lastMessageAtEpochMs != null) {
            DropdownMenuItem(
                text = { Text(if (unread) "Mark as Read" else "Mark as Unread") },
                leadingIcon = {
                    Icon(
                        if (unread) Icons.Outlined.MarkChatRead else Icons.Outlined.MarkChatUnread,
                        contentDescription = null,
                    )
                },
                onClick = {
                    onDismiss()
                    onSetUnread(!unread)
                },
            )
        }
        DropdownMenuItem(
            text = { Text("Delete", color = MaterialTheme.colorScheme.error) },
            leadingIcon = {
                Icon(Icons.Outlined.Delete, contentDescription = null, tint = MaterialTheme.colorScheme.error)
            },
            onClick = {
                onDismiss()
                onDelete()
            },
        )
    }
}

@Composable
internal fun ChatAvatar(chat: Chat, title: String, session: SessionState, background: Color, size: Int = ROW_AVATAR_SIZE) {
    if (chat.isGroup) {
        val currentUid = session.uid.orEmpty()
        val description = ChatListRowLogic.clusterDescription(chat, currentUid) { session.profileIn(chat, it)?.displayName }
        GroupAvatar(
            cluster = ChatListRowLogic.cluster(chat, currentUid),
            profileFor = { session.profileIn(chat, it) },
            size = size,
            modifier = Modifier.clearAndSetSemantics { contentDescription = description },
            background = background,
        )
    } else {
        val other = otherMember(chat, session)
        // Silent in TalkBack: the title right next to it is the same name.
        Box(Modifier.clearAndSetSemantics {}) {
            AvatarCircle(title, other?.avatarColor ?: AvatarPalette.colors.first(), size, other?.photoURL)
        }
    }
}

@Composable
private fun RowTitle(title: String, unread: Boolean, maxLines: Int, modifier: Modifier = Modifier) {
    Text(
        title,
        style = MaterialTheme.typography.titleMedium,
        fontWeight = if (unread) FontWeight.Bold else FontWeight.Medium,
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier,
    )
}

@Composable
private fun RowTime(chat: Chat, unread: Boolean, maxLines: Int, modifier: Modifier = Modifier) {
    Text(
        RelativeTimestamp.string(chat.lastMessageAtEpochMs ?: chat.updatedAtEpochMs),
        style = MaterialTheme.typography.bodySmall,
        fontWeight = if (unread) FontWeight.SemiBold else FontWeight.Normal,
        color = if (unread) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = maxLines,
        modifier = modifier,
    )
}

/** Grows with the text next to it. */
@Composable
private fun MutedIcon(modifier: Modifier) {
    Icon(
        Icons.Filled.NotificationsOff,
        contentDescription = "Muted",
        modifier = modifier.size(with(LocalDensity.current) { 14.sp.toDp() }),
        tint = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

/** Where an icon sits on the first line of the text beside it. */
private fun iconBaseline(icon: Measured): Int = icon.measuredHeight * 7 / 8

/** The last message; in a group it starts with the sender's name in their color. */
@Composable
private fun preview(chat: Chat, session: SessionState, background: Int): AnnotatedString {
    val text = chat.lastMessageText?.ifBlank { null } ?: return AnnotatedString("No messages yet")
    val sender = ChatListRowLogic.senderLabel(chat, session.uid.orEmpty()) { session.profileIn(chat, it)?.displayName }
        ?: return AnnotatedString(text)
    val color = session.profileFor(chat.lastMessageSenderId)?.avatarColor
        ?.let(RgbColor::parse)
        ?.readableOn(RgbColor(background.red, background.green, background.blue))
        ?.let { Color(it.red, it.green, it.blue) }
        ?: MaterialTheme.colorScheme.onSurfaceVariant
    return buildAnnotatedString {
        withStyle(SpanStyle(color = color, fontWeight = FontWeight.SemiBold)) { append("$sender:") }
        append(" $text")
    }
}

/** The other person in a one-to-one chat; null in a group. */
fun otherMember(chat: Chat, session: SessionState): PublicProfile? =
    if (chat.isGroup) null else session.profileIn(chat, ChatIdentity.otherMemberId(chat, session.uid.orEmpty()))
