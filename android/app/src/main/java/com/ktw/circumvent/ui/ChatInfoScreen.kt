package com.ktw.circumvent.ui

import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Feedback
import androidx.compose.material.icons.outlined.PersonRemove
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.ThreadStyle
import com.ktw.circumvent.model.notYetIn
import com.ktw.circumvent.util.ContactInvites
import com.ktw.circumvent.util.DirectoryPerson
import com.ktw.circumvent.util.Invitee
import com.ktw.circumvent.util.MemberSearch
import com.ktw.circumvent.util.MemberSearchState
import com.ktw.circumvent.util.ModerationLogic
import com.ktw.circumvent.util.NewChatPeople

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatInfoScreen(
    chat: Chat,
    session: SessionState,
    info: ChatInfoState,
    invites: List<GroupInvite>,
    background: ShownBackground?,
    isSavingBackground: Boolean,
    onNameChanged: (String) -> Unit,
    onSearchChanged: (String) -> Unit,
    onInvitePerson: (DirectoryPerson) -> Unit,
    onContactsPicked: (Uri) -> Unit,
    onRemoveInvitee: (e164: String) -> Unit,
    onPhoneChanged: (String) -> Unit,
    onInvite: () -> Unit,
    onReport: (uid: String, name: String) -> Unit,
    onSetBlocked: (uid: String, blocked: Boolean) -> Unit,
    removingUid: String?,
    onRemoveMember: (uid: String, name: String) -> Unit,
    onLeave: () -> Unit,
    onOpenLists: () -> Unit,
    onMuteChanged: (Boolean) -> Unit,
    onDisplayNameChanged: (String) -> Unit,
    onThreadStyleChanged: (ThreadStyle) -> Unit,
    onBackgroundPicked: (Uri) -> Unit,
    onBackgroundRemoved: () -> Unit,
    onError: (String) -> Unit,
    onBack: () -> Unit,
) {
    // The phone's Back button closes this screen, not the whole chat.
    BackHandler(onBack = onBack)
    val openInvites = invites.notYetIn(chat)
    // Open invites count toward the limit, as on the server.
    val isFull = chat.memberIds.size + openInvites.size >= NewChatPeople.MAX_MEMBERS
    val context = LocalContext.current
    // Out here because a list row, and its wait for the picker, can scroll away.
    val openContacts = rememberContactPicker(onContactsPicked)
    var confirmLeave by rememberSaveable { mutableStateOf(false) }

    /** The member waiting for the "Block?" question. */
    var confirmBlockUid by rememberSaveable { mutableStateOf<String?>(null) }

    confirmBlockUid?.let { uid ->
        BlockDialog(
            name = session.profileIn(chat, uid)?.displayName ?: "this person",
            onBlock = {
                confirmBlockUid = null
                onSetBlocked(uid, true)
            },
            onDismiss = { confirmBlockUid = null },
        )
    }

    /** The member waiting for the "Remove?" question, which closes if they leave meanwhile. */
    var confirmRemoveUid by rememberSaveable { mutableStateOf<String?>(null) }

    val removalIsPointless = confirmRemoveUid?.let { !ModerationLogic.canRemove(it, chat, session.uid) } == true
    LaunchedEffect(removalIsPointless) {
        if (removalIsPointless) confirmRemoveUid = null
    }

    confirmRemoveUid?.takeUnless { removalIsPointless }?.let { uid ->
        val name = session.profileIn(chat, uid)?.displayName ?: "this person"
        RemoveMemberDialog(
            name = name,
            onRemove = {
                confirmRemoveUid = null
                onRemoveMember(uid, name)
            },
            onDismiss = { confirmRemoveUid = null },
        )
    }

    if (confirmLeave) {
        AlertDialog(
            onDismissRequest = { confirmLeave = false },
            title = { Text("Leave this group?") },
            text = { Text("You won't see this chat or get its messages unless someone invites you back.") },
            confirmButton = {
                TextButton(onClick = {
                    confirmLeave = false
                    onLeave()
                }) {
                    Text("Leave", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmLeave = false }) { Text("Cancel") }
            },
        )
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (chat.isGroup) "Group info" else "Chat info") },
                navigationIcon = {
                    IconButton(onClick = onBack, enabled = !info.isLeaving) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    if (info.name.isSaving) {
                        CircularProgressIndicator(Modifier.padding(end = 16.dp).size(24.dp), strokeWidth = 2.dp)
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                // Keeps the people found by name above the keyboard.
                .imePadding(),
        ) {
            // Above the list, so it can be seen wherever the list is scrolled.
            info.error?.let {
                Text(
                    it,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier
                        .padding(start = 16.dp, end = 16.dp, top = 8.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
            LazyColumn(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .padding(16.dp),
            ) {
                if (chat.isGroup) {
                    item {
                        OutlinedTextField(
                            value = info.name.text,
                            onValueChange = onNameChanged,
                            label = { Text("Group name (optional)") },
                            enabled = !info.name.isSaving,
                            singleLine = true,
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(bottom = 16.dp),
                        )
                    }
                }
                item {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(role = Role.Button, onClick = onOpenLists)
                            .heightIn(min = 48.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Outlined.Checklist, contentDescription = null)
                        Text("Lists", modifier = Modifier.weight(1f).padding(horizontal = 12.dp))
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null)
                    }
                }
                item {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(bottom = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f).padding(end = 12.dp)) {
                            Text("Mute notifications")
                            if (chat.isGroup) {
                                Text(
                                    "You'll still be notified when someone mentions you.",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        Switch(
                            checked = chat.isMutedBy(session.uid.orEmpty()),
                            onCheckedChange = onMuteChanged,
                        )
                    }
                }
                // The server refuses changes to a 1:1 chat while either person is blocked.
                val canRename = ModerationLogic.blockedPerson(chat, session.uid, session.blockedUids) == null
                session.profileFor(session.uid)?.takeIf { canRename }?.let { me ->
                    item { ThreadDisplayNameRow(chat, me, onDisplayNameChanged) }
                }
                item { ThreadStylePicker(chat.threadStyle ?: ThreadStyle.DEFAULT, onThreadStyleChanged) }
                item {
                    ChatBackgroundSection(
                        hasBackground = chat.backgroundPath != null,
                        background = background,
                        isSaving = isSavingBackground,
                        onPicked = onBackgroundPicked,
                        onRemove = onBackgroundRemoved,
                        onError = onError,
                    )
                }
                item { Text("Members", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(bottom = 8.dp)) }
                items(chat.memberIds) { uid ->
                    val isBlocked = uid in session.blockedUids
                    PersonRow(session.profileIn(chat, uid), isBlocked) {
                        if (uid != session.uid) {
                            val name = session.profileIn(chat, uid)?.displayName ?: "this person"
                            MemberMenu(
                                name = name,
                                isBlocked = isBlocked,
                                isWorking = session.changingBlockUid == uid || removingUid == uid,
                                canChangeBlock = session.changingBlockUid == null,
                                onReport = { onReport(uid, name) },
                                onBlock = { confirmBlockUid = uid },
                                onUnblock = { onSetBlocked(uid, false) },
                                canRemove = ModerationLogic.canRemove(uid, chat, session.uid),
                                isRemoveEnabled = removingUid == null && !info.isLeaving,
                                onRemove = { confirmRemoveUid = uid },
                            )
                        }
                    }
                }
                if (openInvites.isNotEmpty()) {
                    item {
                        Column(Modifier.padding(top = 16.dp, bottom = 8.dp)) {
                            Text("Invited", style = MaterialTheme.typography.titleMedium)
                            Text(
                                "They can't see this chat until they accept.",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    items(openInvites) { PersonRow(session.profileIn(chat, it.uid), it.uid in session.blockedUids) }
                }
                if (chat.isGroup) {
                    item {
                        InviteFromContacts(
                            contacts = info.contacts,
                            isFull = isFull,
                            onChoose = {
                                if (!openContacts()) onError("Couldn't open Contacts. Type the number in instead.")
                            },
                            onSendInvite = { invitee ->
                                if (!openInvite(context, invitee)) {
                                    onError("There's no app on this phone to send the invite with.")
                                }
                            },
                            onRemove = onRemoveInvitee,
                        )
                    }
                    memberSearch(chat, openInvites, isFull, info.search, onSearchChanged, onInvitePerson)
                    item {
                        OutlinedTextField(
                            value = info.phone,
                            onValueChange = onPhoneChanged,
                            enabled = !info.isInviting,
                            label = { Text("Invite by phone number") },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 12.dp),
                        )
                        info.inviteStatus?.let {
                            Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp))
                        }
                        Button(onClick = onInvite, enabled = !info.isInviting, modifier = Modifier.padding(top = 8.dp)) {
                            Text("Invite")
                        }
                        TextButton(
                            onClick = { confirmLeave = true },
                            enabled = !info.isLeaving && !info.name.isSaving && removingUid == null,
                            modifier = Modifier.padding(top = 16.dp),
                        ) {
                            Text(
                                if (info.isLeaving) "Leaving…" else "Leave group",
                                color = MaterialTheme.colorScheme.error,
                            )
                            if (info.isLeaving) {
                                CircularProgressIndicator(Modifier.padding(start = 8.dp).size(16.dp), strokeWidth = 2.dp)
                            }
                        }
                    }
                }
            }
        }
    }
}

/** "Invite someone": picks people from the phone's contacts. Shows no phone numbers. */
@Composable
private fun InviteFromContacts(
    contacts: ContactInvites,
    isFull: Boolean,
    onChoose: () -> Unit,
    onSendInvite: (Invitee) -> Unit,
    onRemove: (e164: String) -> Unit,
) {
    Column(Modifier.padding(top = 16.dp)) {
        Text("Invite someone", style = MaterialTheme.typography.titleMedium)
        Text(
            if (isFull) {
                "This group is full (${NewChatPeople.MAX_MEMBERS} people, counting open invites)."
            } else {
                "People join when they accept your invite."
            },
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        OutlinedButton(
            onClick = onChoose,
            enabled = !isFull && !contacts.isWorking,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 8.dp),
        ) {
            if (contacts.isWorking) {
                CircularProgressIndicator(Modifier.padding(end = 8.dp).size(16.dp), strokeWidth = 2.dp)
            }
            Text(if (contacts.isWorking) "Inviting…" else "Choose from Contacts")
        }
        Column(Modifier.semantics { liveRegion = LiveRegionMode.Polite }) {
            contacts.status?.let {
                Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp))
            }
            contacts.error?.let {
                Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 4.dp))
            }
        }
        if (contacts.invitees.isNotEmpty()) {
            Text(
                "Not on Yak Yak yet",
                style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(top = 12.dp),
            )
            Text(
                "Send them a message about Yak Yak. You can invite them to this group after they join.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        contacts.invitees.forEach { invitee ->
            val name = invitee.name ?: ContactInvites.NAMELESS
            Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    if (name == ContactInvites.NAMELESS) name.replaceFirstChar(Char::uppercase) else name,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    onClick = { onRemove(invitee.e164) },
                    enabled = !contacts.isWorking,
                    modifier = Modifier.semantics { contentDescription = "Remove $name" },
                ) {
                    Text("Remove")
                }
                Button(
                    onClick = { onSendInvite(invitee) },
                    modifier = Modifier.semantics { contentDescription = "Send a message to $name" },
                ) {
                    Text("Message")
                }
            }
        }
    }
}

/** Finds people on Yak Yak by name and invites them. */
private fun LazyListScope.memberSearch(
    chat: Chat,
    openInvites: List<GroupInvite>,
    isFull: Boolean,
    search: MemberSearchState,
    onQueryChanged: (String) -> Unit,
    onInvite: (DirectoryPerson) -> Unit,
) {
    item {
        val focusManager = LocalFocusManager.current
        Column(Modifier.padding(top = 8.dp)) {
            OutlinedTextField(
                value = search.query,
                onValueChange = onQueryChanged,
                label = { Text("Search by name") },
                supportingText = { Text("Type at least ${MemberSearch.MIN_QUERY_LENGTH} letters of a name.") },
                singleLine = true,
                keyboardOptions = KeyboardOptions(
                    capitalization = KeyboardCapitalization.Words,
                    autoCorrectEnabled = false,
                    imeAction = ImeAction.Search,
                ),
                // Results come by themselves; the Search key makes room for them.
                keyboardActions = KeyboardActions(onSearch = { focusManager.clearFocus() }),
                modifier = Modifier.fillMaxWidth(),
            )
            // Above the people found, so it isn't pushed under the keyboard.
            val message = search.error ?: search.status
            if (message != null) {
                Text(
                    message,
                    color = if (search.error != null) {
                        MaterialTheme.colorScheme.error
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                    modifier = Modifier
                        .padding(top = 4.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
            if (search.isSearching && search.results.isEmpty()) {
                Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                    Text(
                        "Searching…",
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(start = 8.dp),
                    )
                }
            }
        }
    }
    items(search.results) { person ->
        Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            AvatarCircle(person.displayName, person.avatarColor, 36, person.photoURL)
            Text(
                person.displayName,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .weight(1f)
                    .padding(horizontal = 12.dp),
            )
            when {
                chat.isMember(person.uid) -> Text("Member", color = MaterialTheme.colorScheme.onSurfaceVariant)
                openInvites.any { it.uid == person.uid } ->
                    Text("Invited", color = MaterialTheme.colorScheme.onSurfaceVariant)
                search.invitingUid == person.uid ->
                    CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                else -> OutlinedButton(
                    onClick = { onInvite(person) },
                    enabled = search.invitingUid == null && !isFull,
                    modifier = Modifier.semantics { contentDescription = "Invite ${person.displayName}" },
                ) {
                    Text("Invite")
                }
            }
        }
    }
}

@Composable
private fun PersonRow(profile: PublicProfile?, isBlocked: Boolean, action: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        AvatarCircle(profile?.displayName ?: "Member", profile?.avatarColor ?: AvatarPalette.colors.first(), 36, profile?.photoURL)
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Text(profile?.displayName ?: "Family member")
            if (isBlocked) {
                Text("Blocked", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
        }
        action()
    }
}

/** What can be done about another member. */
@Composable
private fun MemberMenu(
    name: String,
    isBlocked: Boolean,
    isWorking: Boolean,
    /** Blocks change one at a time. */
    canChangeBlock: Boolean,
    onReport: () -> Unit,
    onBlock: () -> Unit,
    onUnblock: () -> Unit,
    canRemove: Boolean,
    isRemoveEnabled: Boolean,
    onRemove: () -> Unit,
) {
    var isOpen by remember { mutableStateOf(false) }
    Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
        if (isWorking) {
            CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
            return@Box
        }
        IconButton(onClick = { isOpen = true }) {
            Icon(Icons.Filled.MoreVert, contentDescription = "Options for $name")
        }
        DropdownMenu(expanded = isOpen, onDismissRequest = { isOpen = false }) {
            DropdownMenuItem(
                text = { Text("Report") },
                leadingIcon = { Icon(Icons.Outlined.Feedback, contentDescription = null) },
                onClick = {
                    isOpen = false
                    onReport()
                },
            )
            DropdownMenuItem(
                text = {
                    Text(
                        if (isBlocked) "Unblock" else "Block",
                        color = if (isBlocked) Color.Unspecified else MaterialTheme.colorScheme.error,
                    )
                },
                leadingIcon = { Icon(Icons.Outlined.Block, contentDescription = null) },
                enabled = canChangeBlock,
                onClick = {
                    isOpen = false
                    if (isBlocked) onUnblock() else onBlock()
                },
            )
            if (canRemove) {
                DropdownMenuItem(
                    text = { Text("Remove from Group", color = MaterialTheme.colorScheme.error) },
                    leadingIcon = { Icon(Icons.Outlined.PersonRemove, contentDescription = null) },
                    enabled = isRemoveEnabled,
                    onClick = {
                        isOpen = false
                        onRemove()
                    },
                )
            }
        }
    }
}
