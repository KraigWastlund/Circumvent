package com.ktw.circumvent.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Info
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.emoji2.emojipicker.EmojiPickerView
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.push.ActiveChatTracker
import com.ktw.circumvent.util.MessagePager
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.RelativeTimestamp
import com.ktw.circumvent.util.TapbackAggregate
import com.ktw.circumvent.util.TapbackLogic
import com.ktw.circumvent.util.TypingPresence

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun ChatThreadScreen(
    chatId: String,
    session: SessionState,
    titleFor: (Chat) -> String,
    onBack: () -> Unit,
    viewModel: ChatThreadViewModel = viewModel(factory = ChatThreadViewModel.factory(chatId, session.uid.orEmpty())),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val listState = rememberSaveable(chatId, saver = LazyListState.Saver) { LazyListState() }
    val autoScroll = remember(listState) { ChatAutoScrollController(listState, state.messages) }
    var showInfo by remember { mutableStateOf(false) }
    var reactionTarget by remember { mutableStateOf<Message?>(null) }
    var emojiReactionTarget by remember { mutableStateOf<Message?>(null) }
    var inspector by remember { mutableStateOf<TapbackAggregate?>(null) }
    val names = state.chat?.memberIds.orEmpty().associateWith { uid ->
        session.publicProfiles[uid]?.displayName ?: "Family"
    }

    DisposableEffect(chatId) {
        ActiveChatTracker.viewingChatId = chatId
        onDispose {
            ActiveChatTracker.viewingChatId = null
            viewModel.clearTyping()
        }
    }

    // Not for older messages: only something new at the bottom has to be marked read.
    LaunchedEffect(state.messages.lastOrNull()?.id) {
        viewModel.markRead()
    }
    LaunchedEffect(state.left) {
        if (state.left) onBack()
    }

    if (showInfo && state.chat != null) {
        ChatInfoScreen(
            chat = state.chat!!,
            session = session,
            onRename = viewModel::rename,
            invites = state.invites,
            onInvite = { phone -> viewModel.inviteByPhone(phone) {} },
            onLeave = viewModel::leave,
            onMuteChanged = viewModel::setMuted,
            onBack = { showInfo = false },
        )
        return
    }

    ChatAutoScrollEffects(
        controller = autoScroll,
        messages = state.messages,
        chat = state.chat,
        currentUid = session.uid.orEmpty(),
        names = names,
        menuOpen = reactionTarget != null,
    )
    if (state.hasOlderMessages) {
        LoadOlderWhenNearTop(
            listState = listState,
            autoScroll = autoScroll,
            // The messages and the loading row.
            rowCount = state.messages.size + 1,
            olderPageCount = state.olderPageCount,
            onLoadOlder = viewModel::loadOlderMessages,
        )
    }

    Box(Modifier.fillMaxSize()) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(state.chat?.let(titleFor) ?: "Chat") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    IconButton(onClick = { showInfo = true }) {
                        Icon(Icons.Filled.Info, contentDescription = "Chat info")
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .imePadding(),
        ) {
            LazyColumn(
                state = listState,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .then(autoScroll.touchModifier)
                    .padding(horizontal = 12.dp),
                // Newest first from the bottom up, so the chat opens at the newest message and the
                // keyboard doesn't cover it. A chat that doesn't fill the screen starts at the top.
                reverseLayout = true,
                verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.Top),
            ) {
                items(state.messages.asReversed(), key = { it.id }) { message ->
                    val chat = state.chat
                    MessageBubble(
                        message = message,
                        outgoing = message.senderId == session.uid,
                        senderName = session.publicProfiles[message.senderId]?.displayName ?: "Family",
                        showSender = chat?.isGroup == true && message.senderId != session.uid,
                        statusText = if (chat != null) {
                            ReadReceiptLogic.statusText(
                                message,
                                state.messages,
                                chat,
                                session.uid.orEmpty(),
                                names,
                            )
                        } else {
                            null
                        },
                        currentUid = session.uid.orEmpty(),
                        onLongPress = { reactionTarget = message },
                        onInspect = { inspector = it },
                    )
                }
                if (state.hasOlderMessages) {
                    item(key = "loadingOlder") {
                        Box(
                            Modifier.fillMaxWidth().padding(vertical = 12.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                        }
                    }
                }
            }
            val typingText = state.chat?.let { chat ->
                val ids = TypingPresence.activeTypistIds(chat.typingAtEpochMs, session.uid.orEmpty(), state.nowEpochMs)
                TypingPresence.indicatorText(ids.map { names[it] ?: "Someone" })
            }
            typingText?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                )
            }
            state.error?.let {
                Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(horizontal = 16.dp))
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(8.dp),
                verticalAlignment = Alignment.Bottom,
            ) {
                OutlinedTextField(
                    value = state.draft,
                    onValueChange = viewModel::onDraftChanged,
                    modifier = Modifier.weight(1f),
                    placeholder = { Text("Message") },
                    maxLines = 5,
                )
                IconButton(
                    onClick = viewModel::send,
                    enabled = state.draft.trim().isNotEmpty(),
                ) {
                    Icon(Icons.AutoMirrored.Filled.Send, contentDescription = "Send")
                }
            }
        }
    }

    reactionTarget?.let { message ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.18f))
                .combinedClickable(onClick = { reactionTarget = null }, onLongClick = {}),
            contentAlignment = Alignment.Center,
        ) {
            val current = message.tapbacks[session.uid.orEmpty()]
            val choices = TapbackLogic.menuChoices(current)
            // Two rows, so all of them fit on a narrow phone.
            val perRow = (choices.size + 2) / 2
            Column(
                modifier = Modifier
                    .background(MaterialTheme.colorScheme.surface, RoundedCornerShape(28.dp))
                    .padding(horizontal = 12.dp, vertical = 8.dp),
            ) {
                val rows = choices.chunked(perRow)
                rows.forEachIndexed { index, row ->
                    Row {
                        row.forEach { tapback ->
                            IconButton(
                                onClick = {
                                    viewModel.toggleReaction(message, tapback)
                                    reactionTarget = null
                                },
                                modifier = Modifier.background(
                                    if (tapback == current) {
                                        MaterialTheme.colorScheme.primary.copy(alpha = 0.18f)
                                    } else {
                                        Color.Transparent
                                    },
                                    CircleShape,
                                ),
                            ) {
                                Text(tapback.emoji, fontSize = 28.sp)
                            }
                        }
                        if (index == rows.lastIndex) {
                            IconButton(onClick = {
                                emojiReactionTarget = message
                                reactionTarget = null
                            }) {
                                Icon(Icons.Default.Add, contentDescription = "More reactions")
                            }
                        }
                    }
                }
            }
        }
    }

    emojiReactionTarget?.let { message ->
        Dialog(onDismissRequest = { emojiReactionTarget = null }) {
            Surface(shape = RoundedCornerShape(28.dp)) {
                AndroidView(
                    factory = { context -> EmojiPickerView(context) },
                    update = { picker ->
                        picker.setOnEmojiPickedListener { item ->
                            Tapback.fromWire(item.emoji)?.let { viewModel.toggleReaction(message, it) }
                            emojiReactionTarget = null
                        }
                    },
                    modifier = Modifier.fillMaxWidth().height(420.dp).padding(8.dp),
                )
            }
        }
    }

    inspector?.let { item ->
        AlertDialog(
            onDismissRequest = { inspector = null },
            title = { Text(item.tapback.emoji) },
            text = { Text(TapbackLogic.inspectorText(item.userIds, names)) },
            confirmButton = {
                TextButton(onClick = { inspector = null }) { Text("OK") }
            },
        )
    }
    }
}

/**
 * Asks for older messages when the user gets near the oldest loaded one. Looks again after every
 * page, in case that one didn't fill the space.
 */
@Composable
private fun LoadOlderWhenNearTop(
    listState: LazyListState,
    autoScroll: ChatAutoScrollController,
    rowCount: Int,
    olderPageCount: Int,
    onLoadOlder: () -> Unit,
) {
    LaunchedEffect(listState, autoScroll, rowCount, olderPageCount) {
        snapshotFlow {
            val layout = listState.layoutInfo
            val rows = layout.visibleItemsInfo
            // Until the new rows are laid out, the old layout would still say "near the top".
            layout.totalItemsCount == rowCount && MessagePager.shouldLoadOlder(
                // Not simply the last one: the order varies while the rows don't fill the screen.
                rowsAbove = rowCount - 1 - (rows.maxOfOrNull { it.index } ?: 0),
                visibleRows = rows.size,
                isScrolledUp = !autoScroll.isAtBottom,
            )
        }.collect { if (it) onLoadOlder() }
    }
}

@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
private fun MessageBubble(
    message: Message,
    outgoing: Boolean,
    senderName: String,
    showSender: Boolean,
    statusText: String?,
    currentUid: String,
    onLongPress: () -> Unit,
    onInspect: (TapbackAggregate) -> Unit,
) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = if (outgoing) Arrangement.End else Arrangement.Start) {
        Column(horizontalAlignment = if (outgoing) Alignment.End else Alignment.Start) {
            if (showSender) {
                Text(senderName, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text(
                text = MessageHelpers.previewText(message),
                color = if (outgoing) Color.White else MaterialTheme.colorScheme.onSurface,
                modifier = Modifier
                    .widthIn(max = 280.dp)
                    .background(
                        if (outgoing) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceVariant,
                        RoundedCornerShape(18.dp),
                    )
                    .combinedClickable(onClick = {}, onLongClick = onLongPress)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
            )
            val aggregates = TapbackLogic.aggregates(message.tapbacks, currentUid)
            if (aggregates.isNotEmpty()) {
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                    modifier = Modifier.widthIn(max = 280.dp).padding(top = 2.dp),
                ) {
                    aggregates.forEach { item ->
                        Text(
                            "${item.tapback.emoji} ${item.count}",
                            style = MaterialTheme.typography.labelSmall,
                            modifier = Modifier
                                .background(
                                    if (item.includesCurrentUser) {
                                        MaterialTheme.colorScheme.primary.copy(alpha = 0.18f)
                                    } else {
                                        MaterialTheme.colorScheme.surfaceVariant
                                    },
                                    RoundedCornerShape(12.dp),
                                )
                                .combinedClickable(onClick = { onInspect(item) }, onLongClick = {})
                                .padding(horizontal = 6.dp, vertical = 3.dp),
                        )
                    }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    RelativeTimestamp.messageTime(message.createdAtEpochMs),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                statusText?.let {
                    Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        if (!outgoing) Spacer(Modifier.weight(1f, fill = false))
    }
}
