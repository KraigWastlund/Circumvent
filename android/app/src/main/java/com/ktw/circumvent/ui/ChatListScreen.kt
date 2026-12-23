package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.RelativeTimestamp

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
) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Chats") },
                navigationIcon = {
                    IconButton(onClick = onSettings) {
                        Icon(Icons.Filled.Person, contentDescription = "Settings")
                    }
                },
                actions = {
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
                LazyColumn(Modifier.fillMaxSize()) {
                    if (status != ChatListStatus.LIST) {
                        item {
                            Box(Modifier.fillParentMaxSize(), contentAlignment = Alignment.Center) {
                                NoChats(status, session.chatsError, onRefresh)
                            }
                        }
                    }
                    items(session.invites, key = { "invite-${it.chatId}" }) { invite ->
                        InviteRow(
                            invite = invite,
                            enabled = session.answeringInvite == null,
                            onAnswer = { accept -> onAnswerInvite(invite, accept) },
                        )
                    }
                    if (status == ChatListStatus.LIST) {
                        session.inviteError?.let { error ->
                            item {
                                Text(error, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(horizontal = 16.dp))
                            }
                        }
                    }
                    items(session.chats, key = { it.id }) { chat ->
                        ChatRow(
                            chat = chat,
                            title = titleFor(chat),
                            colorHex = avatarColor(chat, session),
                            photoURL = otherMember(chat, session)?.photoURL,
                            currentUid = session.uid.orEmpty(),
                            onClick = { onOpenChat(chat.id) },
                        )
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

@Composable
private fun ChatRow(chat: Chat, title: String, colorHex: String, photoURL: String?, currentUid: String, onClick: () -> Unit) {
    val unread = ReadReceiptLogic.isUnread(chat, currentUid)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AvatarCircle(title, colorHex, 44, photoURL)
        Column(Modifier.padding(start = 12.dp).weight(1f)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.weight(1f)) {
                    Text(
                        title,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = if (unread) FontWeight.SemiBold else FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (chat.isMutedBy(currentUid)) {
                        Icon(
                            Icons.Filled.NotificationsOff,
                            contentDescription = "Muted",
                            modifier = Modifier.padding(start = 6.dp).size(14.dp),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                Text(
                    RelativeTimestamp.string(chat.lastMessageAtEpochMs ?: chat.updatedAtEpochMs),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    chat.lastMessageText?.ifBlank { null } ?: "No messages yet",
                    style = MaterialTheme.typography.bodyMedium,
                    color = if (unread) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (unread) {
                    Box(
                        modifier = Modifier
                            .padding(start = 8.dp)
                            .size(10.dp)
                            .clip(CircleShape)
                            .background(MaterialTheme.colorScheme.primary),
                    )
                }
            }
        }
    }
}

private fun avatarColor(chat: Chat, session: SessionState): String =
    otherMember(chat, session)?.avatarColor ?: AvatarPalette.colors.first()

/** The other person in a one-to-one chat; null in a group. */
fun otherMember(chat: Chat, session: SessionState): PublicProfile? =
    if (chat.isGroup) null else session.profileFor(ChatIdentity.otherMemberId(chat, session.uid.orEmpty()))
