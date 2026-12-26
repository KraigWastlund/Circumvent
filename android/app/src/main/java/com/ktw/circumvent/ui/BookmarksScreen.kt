package com.ktw.circumvent.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.BookmarkRemove
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.Bookmark
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.util.RelativeTimestamp
import kotlinx.coroutines.flow.Flow

/** What a bookmark's row shows of its message. */
internal sealed interface BookmarkContent {
    data object Loading : BookmarkContent
    data class Loaded(val message: Message) : BookmarkContent

    /** There is nothing to open: only removing the bookmark is left. */
    data class Gone(val reason: String) : BookmarkContent

    companion object {
        const val LEFT_CHAT = "You're no longer in this chat."

        fun of(message: Message?): BookmarkContent =
            if (message == null || message.isDeleted) Gone("Message deleted") else Loaded(message)
    }
}

/** The messages this person bookmarked in all their chats, newest bookmark first. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BookmarksScreen(
    session: SessionState,
    titleFor: (Chat) -> String,
    messageFor: (Bookmark) -> Flow<Reading<Message?>>,
    onOpen: (Bookmark) -> Unit,
    onRemove: (messageId: String) -> Unit,
    onShowPeople: (Set<String>) -> Unit,
    onRetry: () -> Unit,
    onBack: () -> Unit,
) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Bookmarks") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        val bookmarks = session.bookmarks
        if (bookmarks.isNullOrEmpty()) {
            Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                val error = session.bookmarksError
                when {
                    error != null -> LoadFailedMessage(
                        title = "Couldn't load bookmarks",
                        detail = "The app will keep retrying on its own.\n\n$error",
                        onRetry = onRetry,
                    )
                    bookmarks == null -> LoadingMessage("Loading bookmarks…")
                    else -> CenteredMessage(
                        "No bookmarks yet",
                        "Press and hold a message and choose Bookmark to come back to it later. Only you see your bookmarks.",
                    )
                }
            }
            return@Scaffold
        }
        LazyColumn(Modifier.fillMaxSize().padding(padding)) {
            items(bookmarks, key = { it.messageId }) { bookmark ->
                val chat = session.chats.firstOrNull { it.id == bookmark.chatId }
                val content = if (chat == null && session.chatsLoaded) {
                    BookmarkContent.Gone(BookmarkContent.LEFT_CHAT)
                } else {
                    val loaded by produceState<BookmarkContent>(BookmarkContent.Loading, bookmark.messageId) {
                        messageFor(bookmark).keepListening().collect { value = BookmarkContent.of(it) }
                    }
                    loaded
                }
                BookmarkRow(
                    content = content,
                    chat = chat,
                    chatTitle = chat?.let(titleFor),
                    session = session,
                    onOpen = { onOpen(bookmark) },
                    onRemove = { onRemove(bookmark.messageId) },
                    onShowPeople = onShowPeople,
                )
            }
        }
    }
}

@Composable
private fun BookmarkRow(
    content: BookmarkContent,
    chat: Chat?,
    chatTitle: String?,
    session: SessionState,
    onOpen: () -> Unit,
    onRemove: () -> Unit,
    onShowPeople: (Set<String>) -> Unit,
) {
    val message = (content as? BookmarkContent.Loaded)?.message
    // Someone who left the group may not be known yet.
    LaunchedEffect(message?.senderId) { message?.let { onShowPeople(setOf(it.senderId)) } }
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(enabled = message != null, onClickLabel = "Show in chat", onClick = onOpen)
            .padding(start = 16.dp, end = 4.dp, top = 10.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            if (message != null) {
                val sender = if (message.senderId == session.uid) {
                    "You"
                } else {
                    session.profileIn(chat, message.senderId)?.displayName ?: "Family"
                }
                Text(sender, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
            }
            Text(
                when (content) {
                    BookmarkContent.Loading -> "Loading…"
                    is BookmarkContent.Gone -> content.reason
                    is BookmarkContent.Loaded -> MessageHelpers.previewText(content.message)
                },
                style = MaterialTheme.typography.bodyLarge,
                color = if (message == null) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )
            val details = listOfNotNull(
                chatTitle.takeIf { chat?.isGroup == true || message?.senderId == session.uid || message == null },
                message?.let { RelativeTimestamp.string(it.createdAtEpochMs) },
            )
            if (details.isNotEmpty()) {
                Text(
                    details.joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        IconButton(onClick = onRemove) {
            Icon(Icons.Filled.BookmarkRemove, contentDescription = "Remove bookmark")
        }
    }
}
