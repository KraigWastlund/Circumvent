package com.ktw.circumvent.ui

import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.consumeWindowInsets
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.zIndex
import androidx.emoji2.emojipicker.EmojiPickerView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.currentStateAsState
import androidx.lifecycle.viewmodel.compose.viewModel
import com.ktw.circumvent.data.KlipyClient
import com.ktw.circumvent.data.MediaOutbox
import com.ktw.circumvent.data.VoicePlayer
import com.ktw.circumvent.data.VoiceRecorder
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.model.ThreadStyle
import com.ktw.circumvent.push.ActiveChatTracker
import com.ktw.circumvent.push.PushNotifications
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.MediaLimits
import com.ktw.circumvent.util.MediaViewerTarget
import com.ktw.circumvent.util.MessageDeletion
import com.ktw.circumvent.util.MessageEditing
import com.ktw.circumvent.util.MessageMentions
import com.ktw.circumvent.util.MessagePager
import com.ktw.circumvent.util.ModerationLogic
import com.ktw.circumvent.util.PendingMedia
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.RelativeTimestamp
import com.ktw.circumvent.util.ReportTarget
import com.ktw.circumvent.util.TapbackAggregate
import com.ktw.circumvent.util.TapbackLogic
import com.ktw.circumvent.util.ThreadDays
import com.ktw.circumvent.util.ThreadGrouping
import com.ktw.circumvent.util.TypingPresence
import com.ktw.circumvent.util.waitingIn
import java.time.ZoneId

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatThreadScreen(
    chatId: String,
    session: SessionState,
    titleFor: (Chat) -> String,
    onShowPeople: (Set<String>) -> Unit,
    /** The user left the group. */
    onLeft: () -> Unit,
    onSetBlocked: (uid: String, blocked: Boolean) -> Unit,
    onError: (String) -> Unit,
    /** Null hides the Back button: the chat list is beside the chat. */
    onBack: (() -> Unit)?,
    bookmarking: ThreadBookmarks,
    viewModel: ChatThreadViewModel = viewModel(factory = ChatThreadViewModel.factory(chatId, session.uid.orEmpty())),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val outbox by MediaOutbox.shared.items.collectAsStateWithLifecycle()
    val allStaged by MediaOutbox.shared.staged.collectAsStateWithLifecycle()
    val staged = remember(allStaged, chatId) { allStaged.filter { it.chatId == chatId } }
    // The list below must use this and not `state.messages`. It can be laid out again during a scroll
    // before this screen has recomposed; reading the state there gives newer messages than
    // `pendingMedia` was made for. A photo just sent is then in both, and the same key twice crashes.
    val messages = state.messages
    val pendingMedia = remember(outbox, messages) { outbox.waitingIn(chatId, messages) }
    val listState = rememberSaveable(chatId, saver = LazyListState.Saver) { LazyListState() }
    val autoScroll = remember(listState) { ChatAutoScrollController(listState, state.messages, pendingMedia) }
    val bookmarkJump = remember(listState, autoScroll) { BookmarkJump(listState, autoScroll) }
    val photoLibrary = rememberLauncherForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia(MediaLimits.MAX_PICKED),
    ) { uris ->
        // Into the message box, to add text or take one out before sending. Some may already be
        // there, and phones without the photo picker open Files instead, which has no limit.
        val allFit = MediaOutbox.shared.stage(uris.map { it.toString() }, chatId, session.uid.orEmpty())
        if (!allFit) onError("You can send up to ${MediaLimits.MAX_PICKED} photos and videos at a time.")
    }
    val camera = rememberChatCamera(
        onTaken = { MediaOutbox.shared.send(it, chatId, session.uid.orEmpty()) },
        onError = onError,
    )
    val receivePictures = rememberPictureReceiver(
        onPhoto = { MediaOutbox.shared.send(it, chatId, session.uid.orEmpty()) },
        onError = onError,
    )
    val recorder = viewModel.recorder
    val voice = rememberVoiceControls(
        recorder,
        onRecorded = { MediaOutbox.shared.sendVoice(it, chatId, session.uid.orEmpty()) },
        onError = onError,
    )
    val video = rememberVideoClipControls(
        chat = recorder,
        onRecorded = { MediaOutbox.shared.sendClip(it, chatId, session.uid.orEmpty()) },
        onError = onError,
    )
    val recordPicker = rememberRecordPicker(voice, video)
    // Something opens over the chat. A voice message waits; an unfinished video is discarded.
    val stopRecording = {
        recorder.interrupt()
        video?.recorder?.interrupt()
    }
    val draftHasFormatting by remember(viewModel) { derivedStateOf { viewModel.draft.hasFormatting } }
    // What the messages and the message box share, above the keyboard.
    var threadHeight by remember { mutableIntStateOf(0) }
    val stagedStripHeight = with(LocalDensity.current) { StagedStripHeight.roundToPx() }
    // The effects for the message in the box, after a long press on Send.
    var isChoosingEffect by rememberSaveable { mutableStateOf(false) }
    val effects = viewModel.effects
    var reactionTarget by remember { mutableStateOf<Message?>(null) }
    // Where the message with the open menu is on screen, kept up to date while the list moves.
    var menuTarget by remember { mutableStateOf<MessageMenuTarget?>(null) }
    // The current version of that message; the menu closes if it goes away or is deleted.
    val menuMessage = reactionTarget?.let { target ->
        state.messages.firstOrNull { it.id == target.id && !it.isDeleted }
    }
    var deleteTarget by remember { mutableStateOf<Message?>(null) }
    var selectableText by remember { mutableStateOf<String?>(null) }
    var emojiReactionTarget by remember { mutableStateOf<Message?>(null) }
    var inspector by remember { mutableStateOf<TapbackAggregate?>(null) }
    // The message whose photo or video is open full screen. Kept when the phone is turned.
    var viewedMessageId by rememberSaveable { mutableStateOf<String?>(null) }
    val viewerTarget = viewedMessageId?.let { id ->
        state.messages.firstOrNull { it.id == id }?.let(MediaViewerTarget::of)
    }
    val people = remember(state.chat, state.messages) { ChatIdentity.people(state.chat, state.messages) }
    val names = people.associateWith { uid -> session.profileIn(state.chat, uid)?.displayName ?: "Family" }

    // Group info also names the people who are invited.
    // A shared list names who checked things off, who may have left.
    val checkedOffBy = viewModel.sharedLists?.open?.content?.elements.orEmpty().mapNotNull { it.doneBy }.toSet()
    // So does a game, whose players may have left as well.
    val players = viewModel.games.people
    val followed = remember(people, state.invites, checkedOffBy, players) {
        people + state.invites.map { it.uid } + checkedOffBy + players
    }
    LaunchedEffect(followed) { onShowPeople(followed) }
    // The other person in this one-to-one chat, when the user has blocked them.
    val blockedUid = ModerationLogic.blockedPerson(state.chat, session.uid, session.blockedUids)
    val myName = session.profileIn(state.chat, session.uid)?.displayName
    val mentionPeople = remember(state.chat, session.publicProfiles, session.uid) {
        MessageMentions.candidates(state.chat, session.uid, session::profileFor)
    }
    LaunchedEffect(mentionPeople) { viewModel.draft.mentionPeople = mentionPeople }
    val zone = ZoneId.systemDefault()
    val dayStarts = remember(state.messages, zone) { ThreadDays.startIds(state.messages, zone) }
    val runStarts = remember(state.messages, zone) { ThreadGrouping.runStartIds(state.messages, zone) }
    // A date line already separates people, so rows below one get no extra space.
    val senderChanges = remember(state.messages, dayStarts) {
        ThreadGrouping.senderChangeIds(state.messages) - dayStarts
    }
    val style = state.chat?.threadStyle ?: ThreadStyle.DEFAULT
    val background = rememberChatBackground(state.chat)

    val activity = LocalActivity.current
    val currentProfiles by rememberUpdatedState(session.publicProfiles)
    val currentBookmarking by rememberUpdatedState(bookmarking)
    // Resumed means on screen: not in the background and not behind the lock screen.
    LifecycleResumeEffect(chatId) {
        ActiveChatTracker.viewingChatId = chatId
        viewModel.cameOnScreen()
        onPauseOrDispose {
            // When another chat takes this one's place, that one is shown before this one goes away.
            if (ActiveChatTracker.viewingChatId == chatId) ActiveChatTracker.viewingChatId = null
            viewModel.wentOffScreen()
        }
    }
    DisposableEffect(chatId) {
        onDispose {
            viewModel.clearTyping()
            // The chat list beside Group info can open something else, which must save the name too.
            if (activity?.isChangingConfigurations != true) {
                viewModel.cancelPickedBackground()
                viewModel.closeInfo(currentProfiles)
                // Left before it was found: it shouldn't jump there another time.
                currentBookmarking.run { opening?.let(onOpened) }
            }
        }
    }
    val context = LocalContext.current
    // Again for a new message: its push can come in while the app is on its way to the screen.
    LifecycleResumeEffect(chatId, state.messages.lastOrNull()?.id) {
        PushNotifications.clearChat(context, chatId)
        onPauseOrDispose {}
    }

    VoicePlaybackInThread(
        chatId,
        state.messages,
        session.uid.orEmpty(),
        playNew = voice?.isLiveMode == true && !recorder.isActive && video?.recorder?.isActive != true &&
            viewerTarget == null &&
            state.info == null && state.report == null && state.editDrafts.isEmpty() && viewModel.gifPicker == null &&
            viewModel.formatEditor == null && viewModel.sharedLists == null && viewModel.openGame == null,
        isRecording = recorder.phase == VoiceRecorder.Phase.Recording,
    )

    // Nothing else is open, so a game that was just started may take the screen.
    val canOpenGame by rememberUpdatedState(
        !state.accessLost && blockedUid == null && state.info == null && state.report == null &&
            state.editDrafts.isEmpty() && viewModel.gifPicker == null && viewModel.formatEditor == null &&
            viewModel.sharedLists == null && viewerTarget == null && reactionTarget == null && deleteTarget == null &&
            emojiReactionTarget == null && selectableText == null && inspector == null && !isChoosingEffect &&
            !recorder.isActive && video?.recorder?.isActive != true,
    )

    // Not for older messages: only something new at the bottom has to be marked read.
    LaunchedEffect(state.messages.lastOrNull()?.id) {
        viewModel.markRead()
    }
    LaunchedEffect(bookmarking.opening) {
        // Beside the list, something else can be open over the messages.
        if (bookmarking.opening != null) {
            viewModel.closeLists()
            viewModel.closeGame()
            viewModel.closeFormatEditor()
            viewModel.cancelPickedBackground()
            viewModel.closeInfo(currentProfiles)
            viewedMessageId = null
        }
    }
    LaunchedEffect(state.left) {
        if (state.left) onLeft()
    }
    LaunchedEffect(state.accessLost) {
        if (state.accessLost) {
            reactionTarget = null
            deleteTarget = null
            emojiReactionTarget = null
            isChoosingEffect = false
            viewModel.closeGifs()
            viewModel.closeFormatEditor()
            viewModel.closeLists()
            viewModel.closeGame()
            viewModel.cancelPickedBackground()
            recorder.cancel()
            video?.recorder?.cancel()
        }
    }

    LaunchedEffect(blockedUid) {
        // Blocked from another phone, perhaps: what needs the message box goes away with it.
        if (blockedUid != null) {
            emojiReactionTarget = null
            isChoosingEffect = false
            viewModel.closeGifs()
            viewModel.closeFormatEditor()
            recorder.cancel()
            video?.recorder?.cancel()
        }
    }

    state.report?.let { report ->
        ReportScreen(
            report,
            onReason = viewModel::onReportReason,
            onNote = viewModel::onReportNote,
            onSend = viewModel::sendReport,
            onClose = viewModel::closeReport,
        )
        return
    }

    // Over Chat info when opened from there, so Back returns to it.
    viewModel.sharedLists?.let { lists ->
        SharedListsScreen(lists, session, state.chat, onClose = viewModel::closeLists)
        return
    }

    viewModel.openGame?.let { play ->
        val uid = session.uid.orEmpty()
        val nameOf = { player: String -> session.profileIn(state.chat, player)?.displayName }
        val isCardDeleted = state.messages.any { it.id == play.gameId && it.isDeleted }
        when (play) {
            is WordGuessPlay -> WordGuessScreen(play, uid, nameOf, isCardDeleted, onClose = viewModel::closeGame)
            is TriviaPlay -> TriviaScreen(play, uid, nameOf, isCardDeleted, onClose = viewModel::closeGame)
            is GemBlitzPlay -> GemBlitzScreen(play, uid, nameOf, isCardDeleted, onClose = viewModel::closeGame)
            is WordHuntPlay -> WordHuntScreen(play, uid, nameOf, isCardDeleted, onClose = viewModel::closeGame)
            is LinksPlay -> LinksScreen(play, uid, nameOf, isCardDeleted, onClose = viewModel::closeGame)
            is Sprint2048Play -> Sprint2048Screen(play, uid, nameOf, isCardDeleted, onClose = viewModel::closeGame)
            is SudokuPlay -> SudokuScreen(play, uid, nameOf, isCardDeleted, onClose = viewModel::closeGame)
            is WordBombPlay ->
                WordBombScreen(play, uid, { session.profileIn(state.chat, it) }, isCardDeleted, onClose = viewModel::closeGame)
            is QuickDrawPlay -> QuickDrawScreen(play, uid, nameOf, isCardDeleted, onClose = viewModel::closeGame)
        }
        return
    }

    val chat = state.chat
    val info = state.info
    val pickedBackground = viewModel.pickedBackground
    if (info != null && chat != null && pickedBackground != null) {
        BackgroundPositionScreen(
            pickedBackground.image,
            onCancel = viewModel::cancelPickedBackground,
            onConfirm = viewModel::setPickedBackground,
        )
        return
    }
    val appContext = LocalContext.current.applicationContext
    if (info != null && chat != null) {
        ChatInfoScreen(
            chat = chat,
            session = session,
            info = info,
            invites = state.invites,
            background = background,
            isSavingBackground = state.isSavingBackground,
            onNameChanged = viewModel::onGroupNameChanged,
            onSearchChanged = viewModel::onSearchChanged,
            onInvitePerson = viewModel::invite,
            onContactsPicked = { uri ->
                viewModel.inviteContacts(session.phoneNumber) { ContactPicker.read(appContext, uri) }
            },
            onRemoveInvitee = viewModel::removeInvitee,
            onPhoneChanged = viewModel::onInvitePhoneChanged,
            onInvite = viewModel::inviteByPhone,
            onReport = { uid, name -> viewModel.startReport(ReportTarget(chatId, uid, name)) },
            onSetBlocked = onSetBlocked,
            removingUid = state.removingUid,
            onRemoveMember = viewModel::removeMember,
            onLeave = viewModel::leave,
            onOpenLists = { viewModel.openLists() },
            onMuteChanged = viewModel::setMuted,
            onDisplayNameChanged = viewModel::setDisplayName,
            onThreadStyleChanged = viewModel::setThreadStyle,
            onBackgroundPicked = { uri -> viewModel.pickBackground { PickedBackground.from(appContext, uri) } },
            onBackgroundRemoved = viewModel::removeBackground,
            onError = onError,
            onBack = { viewModel.closeInfo(session.publicProfiles) },
        )
        return
    }

    val editDraft = state.editDrafts.firstOrNull()
    // Deleted from another device meanwhile: there is nothing left to edit.
    val editIsPointless = editDraft != null &&
        state.messages.any { it.id == editDraft.message.id && it.isDeleted }
    LaunchedEffect(editIsPointless) {
        if (editIsPointless) viewModel.cancelEditing()
    }
    if (editDraft != null && !editIsPointless) {
        key(editDraft) {
            EditMessageScreen(
                draft = editDraft,
                onSave = viewModel::saveEdit,
                onCancel = viewModel::cancelEditing,
            )
        }
        return
    }

    viewModel.formatEditor?.let { editor ->
        FormatMessageScreen(
            editor,
            draft = viewModel.draft,
            onTextChanged = viewModel::onDraftChanged,
            onSend = viewModel::sendFormatted,
            onClose = viewModel::closeFormatEditor,
        )
        return
    }

    // Only down here, where the messages show: under another screen effects wait.
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val canPlayEffects = lifecycle == Lifecycle.State.RESUMED && viewerTarget == null
    LaunchedEffect(state.messages, state.chat != null, canPlayEffects) {
        if (canPlayEffects) effects.arrived(state.messages, animate = animationsAreOn())
    }

    ChatAutoScrollEffects(
        controller = autoScroll,
        messages = state.messages,
        pendingMedia = pendingMedia,
        chat = state.chat,
        currentUid = session.uid.orEmpty(),
        names = names,
        menuOpen = menuMessage != null,
    )
    if (state.hasOlderMessages) {
        LoadOlderWhenNearTop(
            listState = listState,
            autoScroll = autoScroll,
            // With the loading row.
            rowCount = pendingMedia.size + state.messages.size + 1,
            olderPageCount = state.olderPageCount,
            onLoadOlder = viewModel::loadOlderMessages,
        )
    }

    Box(
        Modifier
            .fillMaxSize()
            // With the keyboard up, Back would otherwise only close the keyboard.
            .closesMenuOnBack(enabled = menuMessage != null) { reactionTarget = null },
    ) {
    // Behind everything and outside the keyboard's padding, so it never moves.
    background?.let { ChatBackgroundPhoto(it, Modifier.fillMaxSize()) }
    Scaffold(
        containerColor = if (background != null) Color.Transparent else MaterialTheme.colorScheme.background,
        contentColor = MaterialTheme.colorScheme.onBackground,
        // TalkBack shouldn't reach the chat behind a full-screen photo or video.
        modifier = if (viewerTarget != null) {
            Modifier.clearAndSetSemantics {}
        } else {
            Modifier.behindMessageMenu(menuOpen = menuMessage != null)
        },
        topBar = {
            TopAppBar(
                title = { ThreadTitle(state.chat, session, titleFor) },
                navigationIcon = {
                    if (onBack != null) {
                        UnreadBackButton(
                            otherUnread = ReadReceiptLogic.otherUnreadCount(
                                session.chats,
                                openChatId = chatId,
                                currentUid = session.uid.orEmpty(),
                            ),
                            onClick = onBack,
                        )
                    }
                },
                actions = {
                    if (!state.accessLost) {
                        IconButton(onClick = {
                            stopRecording()
                            viewModel.openInfo()
                        }) {
                            Icon(Icons.Filled.Info, contentDescription = "Chat info")
                        }
                    }
                },
            )
        },
    ) { padding ->
        ThreadOnBackground(hasPhoto = state.chat?.backgroundPath != null) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                // The keyboard's height includes the navigation bar, which `padding` already leaves free.
                .consumeWindowInsets(padding)
                .imePadding()
                .onSizeChanged { threadHeight = it.height },
        ) {
            Box(Modifier.weight(1f).fillMaxWidth()) {
            val timeReveal = rememberThreadTimeReveal()
            val density = LocalDensity.current
            val liftConnection = remember(autoScroll) { ThreadLiftConnection(autoScroll.lift) }
            LazyColumn(
                state = listState,
                modifier = Modifier
                    .swipeDownClosesKeyboard()
                    .fillMaxSize()
                    // Messages pulled aside stay off the chat list beside this one.
                    .clipToBounds()
                    .effectShake(effects)
                    .revealsSentTimes(timeReveal, enabled = menuMessage == null)
                    .then(autoScroll.touchModifier)
                    // At the bottom, swiping on pushes the messages off the top.
                    .nestedScroll(liftConnection)
                    .padding(horizontal = 12.dp),
                // Newest first from the bottom up, so the chat opens at the newest message and the
                // keyboard doesn't cover it. A chat that doesn't fill the screen starts at the top.
                reverseLayout = true,
                contentPadding = remember(autoScroll, density) { ThreadLiftPadding(autoScroll.lift, density) },
                verticalArrangement = Arrangement.spacedBy(style.rowSpacing.dp, Alignment.Top),
            ) {
                // Same key as the message it becomes, so that takes its place in the list.
                items(pendingMedia.asReversed(), key = { it.id }, contentType = { "pending" }) { item ->
                    val isFirstAfterSomeoneElse = item.id == pendingMedia.first().id &&
                        ThreadGrouping.changesSender(messages.lastOrNull(), item.senderId)
                    Box(Modifier.padding(top = if (isFirstAfterSomeoneElse) style.senderChangeSpacing.dp else 0.dp)) {
                        SentTimeRow(timeReveal, time = null, spokenTime = null) {
                            PendingMediaBubble(
                                item,
                                bubbleColors = if (style == ThreadStyle.BUBBLES) {
                                    val sender = session.profileIn(state.chat, item.senderId)
                                    threadBubbleColors(sender?.avatarColor, sender?.bubbleTextColor, outgoing = true)
                                } else {
                                    plainVoiceColors()
                                },
                                onRetry = { MediaOutbox.shared.retry(item.id) },
                                onDiscard = { MediaOutbox.shared.discard(item.id) },
                                leadingInset = style.pendingMediaInset,
                            )
                        }
                    }
                }
                items(messages.asReversed(), key = { it.id }) { message ->
                    val outgoing = message.senderId == session.uid
                    val profile = session.profileIn(state.chat, message.senderId)
                    val statusText = state.chat?.let { chat ->
                        ReadReceiptLogic.statusText(message, messages, chat, session.uid.orEmpty(), names)
                    }
                    val tombstone = if (message.isDeleted) {
                        // Whoever deleted it may have left the group since.
                        val deleter = message.deletedBy ?: message.senderId
                        val name = session.profileIn(state.chat, deleter)?.displayName
                        Tombstone(
                            MessageDeletion.tombstoneText(message, listOfNotNull(name).associateBy { deleter }),
                            MessageDeletion.tombstoneTimeText(message, state.nowEpochMs),
                        )
                    } else {
                        null
                    }
                    val onLongPress = {
                        if (!state.accessLost) {
                            menuTarget = null
                            reactionTarget = message
                        }
                    }
                    val onOpenMedia = {
                        VoicePlayer.shared.pause()
                        stopRecording()
                        viewedMessageId = message.id
                    }
                    val effect = RowEffect.of(effects, message)
                    val game = message.game?.let { kind ->
                        val followedGame by viewModel.games.follow(message.id).collectAsStateWithLifecycle()
                        GameCardInfo(
                            kind,
                            GameCardState.of(kind, followedGame, session.uid.orEmpty()) {
                                session.profileIn(state.chat, it)?.displayName
                            },
                            onOpen = {
                                if (!state.accessLost) {
                                    VoicePlayer.shared.pause()
                                    stopRecording()
                                    viewModel.openGame(message.id, kind)
                                }
                            },
                        )
                    }
                    Column(
                        Modifier
                            // A bubble that grows goes over its neighbors.
                            .zIndex(if (effect?.isPlaying == true) 1f else 0f)
                            .then(bookmarkJump.glowModifier(message.id, MaterialTheme.colorScheme.primary))
                            .padding(top = if (message.id in senderChanges) style.senderChangeSpacing.dp else 0.dp),
                        verticalArrangement = Arrangement.spacedBy(style.rowSpacing.dp),
                    ) {
                        if (message.id in dayStarts) {
                            // `nowEpochMs` keeps ticking, so "Today" turns over at midnight.
                            DayDivider(RelativeTimestamp.dayTitle(message.createdAtEpochMs, state.nowEpochMs, zone))
                        }
                        if (message.id == state.unread.dividerId) UnreadDivider()
                        val isSystem = message.type.isSystem
                        SentTimeRow(
                            timeReveal,
                            time = if (isSystem) null else RelativeTimestamp.messageTime(message.createdAtEpochMs),
                            // A deleted message already says when it was deleted.
                            spokenTime = if (isSystem || message.isDeleted) {
                                null
                            } else {
                                RelativeTimestamp.messageStamp(message.createdAtEpochMs, state.nowEpochMs, zone)
                            },
                        ) {
                            if (isSystem) {
                                SystemMessageRow(
                                    MessageHelpers.previewText(message),
                                    icon = if (message.type == MessageType.LIST_CHANGE) Icons.Outlined.Checklist else null,
                                    onOpen = message.list?.takeUnless { state.accessLost }?.let { list ->
                                        {
                                            VoicePlayer.shared.pause()
                                            stopRecording()
                                            viewModel.openLists(list)
                                        }
                                    },
                                )
                            } else if (style != ThreadStyle.BUBBLES) {
                                StyledMessageRow(
                                    style = style,
                                    message = message,
                                    sender = MessageSender(
                                        name = profile?.displayName ?: "Family",
                                        colorHex = profile?.avatarColor ?: AvatarPalette.colors.first(),
                                        photoURL = profile?.photoURL,
                                    ),
                                    startsRun = message.id in runStarts,
                                    statusText = statusText,
                                    currentUid = session.uid.orEmpty(),
                                    tombstone = tombstone,
                                    menuOpen = menuMessage?.id == message.id,
                                    onLongPress = onLongPress,
                                    onMenuTarget = { menuTarget = it },
                                    onOpenMedia = onOpenMedia,
                                    onInspect = { inspector = it },
                                    effect = effect,
                                    game = game,
                                    isBookmarked = message.id in bookmarking.ids,
                                )
                            } else if (tombstone != null) {
                                Box(
                                    Modifier.fillMaxWidth(),
                                    contentAlignment = if (outgoing) Alignment.CenterEnd else Alignment.CenterStart,
                                ) {
                                    DeletedMessageBubble(
                                        tombstone.text,
                                        tombstone.timeText,
                                        if (outgoing) Alignment.End else Alignment.Start,
                                    )
                                }
                            } else {
                                MessageBubble(
                                    message = message,
                                    outgoing = outgoing,
                                    senderName = profile?.displayName ?: "Family",
                                    showSender = state.chat?.isGroup == true && !outgoing,
                                    senderColorHex = profile?.avatarColor,
                                    senderTextColorHex = profile?.bubbleTextColor,
                                    senderPhotoURL = profile?.photoURL,
                                    statusText = statusText,
                                    currentUid = session.uid.orEmpty(),
                                    menuOpen = menuMessage?.id == message.id,
                                    onLongPress = onLongPress,
                                    onMenuTarget = { menuTarget = it },
                                    onOpenMedia = onOpenMedia,
                                    onInspect = { inspector = it },
                                    effect = effect,
                                    game = game,
                                    isBookmarked = message.id in bookmarking.ids,
                                )
                            }
                        }
                    }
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
            JumpToLastRead(
                listState = listState,
                autoScroll = autoScroll,
                state = state,
                pendingCount = pendingMedia.size,
                onLoadOlder = viewModel::loadOlderMessages,
                onVisited = viewModel::unreadVisited,
                modifier = Modifier.align(Alignment.BottomCenter).padding(horizontal = 12.dp, vertical = 8.dp),
            )
            JumpToBookmark(
                bookmarkJump,
                bookmarking,
                state = state,
                pendingCount = pendingMedia.size,
                onLoadOlder = viewModel::loadOlderMessages,
                onError = onError,
                modifier = Modifier.align(Alignment.TopCenter).padding(8.dp),
            )
            }
            if (state.accessLost) {
                AccessLostNotice()
            } else {
                val typingText = state.chat?.let { chat ->
                    val typingAt = TypingPresence.combined(state.typingAtEpochMs, olderVersions = chat.typingAtEpochMs)
                    val ids = TypingPresence.activeTypistIds(typingAt, session.uid.orEmpty(), state.nowEpochMs)
                    TypingPresence.indicatorText(ids.map { names[it] ?: "Someone" })
                }
                typingText?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp).photoChip(),
                    )
                }
                if (state.messagesFailed && state.messages.isEmpty()) {
                    Text(
                        "Couldn't load messages. Retrying…",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp).photoChip(),
                    )
                }
                state.error?.let {
                    Text(
                        it,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 16.dp).photoChip(opaque = true),
                    )
                }
                if (blockedUid != null) {
                    BlockedChatBar(
                        name = session.profileIn(state.chat, blockedUid)?.displayName ?: "this person",
                        isWorking = session.changingBlockUid != null,
                        onUnblock = { onSetBlocked(blockedUid, false) },
                    )
                } else {
                    val isTriviaReady by viewModel.games.isTriviaReady.collectAsStateWithLifecycle()
                    voice?.let { VoiceNotices(it) }
                    video?.let { VideoClipPanel(it, threadHeight, previewAtStart = recordPicker != null) }
                    if (!recorder.isActive && video?.recorder?.isActive != true) {
                        StagedMediaStrip(staged, onRemove = MediaOutbox.shared::unstage, Modifier.composerBar())
                        DraftMentionStrip(viewModel.draft, Modifier.composerBar())
                    }
                    MessageComposer(
                        draft = viewModel.draft,
                        // Each feature adds its action here once it works.
                        menu = ComposerMenu(
                            onPhotoLibrary = {
                                photoLibrary.launch(
                                    PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo),
                                )
                            },
                            onTakePhoto = camera?.takePhoto,
                            onTakeVideo = camera?.takeVideo,
                            onGif = if (KlipyClient.shared != null) viewModel::openGifs else null,
                            onWordGuess = {
                                viewModel.startGame(GameKind.WordGuessGame) { canOpenGame }
                            },
                            onTrivia = { level ->
                                viewModel.startGame(GameKind.TriviaGame(level)) { canOpenGame }
                            },
                            isTriviaReady = isTriviaReady,
                            onGemBlitz = {
                                viewModel.startGame(GameKind.GemBlitzGame) { canOpenGame }
                            },
                            onWordHunt = {
                                viewModel.startGame(GameKind.WordHuntGame) { canOpenGame }
                            },
                            onLinks = {
                                viewModel.startGame(GameKind.LinksGame) { canOpenGame }
                            },
                            onSprint = {
                                viewModel.startGame(GameKind.SprintGame) { canOpenGame }
                            },
                            onSudoku = {
                                viewModel.startGame(GameKind.SudokuGame) { canOpenGame }
                            },
                            onWordBomb = {
                                viewModel.startGame(GameKind.WordBombGame) { canOpenGame }
                            },
                            onQuickDraw = {
                                viewModel.startGame(GameKind.QuickDrawGame) { canOpenGame }
                            },
                            onLists = {
                                stopRecording()
                                viewModel.openLists()
                            },
                            onFormat = {
                                stopRecording()
                                viewModel.openFormatEditor()
                            },
                            hasFormatting = draftHasFormatting,
                            effect = viewModel.draft.effect,
                        ),
                        availableHeight = { if (staged.isEmpty()) threadHeight else threadHeight - stagedStripHeight },
                        hasMedia = staged.isNotEmpty(),
                        onDraftChanged = viewModel::onDraftChanged,
                        onSend = { viewModel.send() },
                        onChooseEffect = { isChoosingEffect = true },
                        onPastePictures = receivePictures,
                        voice = voice,
                        video = video,
                        picker = recordPicker,
                        modifier = Modifier.composerBar(),
                    )
                }
            }
        }
        }
    }

    EffectOverlay(effects, Modifier.fillMaxSize())

    val menu = menuMessage?.let { message ->
        MessageMenu(
            outgoing = style == ThreadStyle.BUBBLES && message.senderId == session.uid,
            canReact = blockedUid == null,
            current = message.tapbacks[session.uid.orEmpty()],
            reactionCounts = session.profile?.reactionCounts.orEmpty(),
            onPick = { tapback ->
                viewModel.toggleReaction(message, tapback)
                reactionTarget = null
            },
            onMore = {
                emojiReactionTarget = message
                reactionTarget = null
            },
            copyableText = MessageHelpers.copyableText(message),
            onSelectText = { text ->
                selectableText = text
                reactionTarget = null
            },
            isBookmarked = message.id in bookmarking.ids,
            // The server only takes bookmarks of messages it has.
            onBookmark = if (message.isSending) {
                null
            } else {
                {
                    bookmarking.toggle(message)
                    reactionTarget = null
                }
            },
            onEdit = if (blockedUid == null && MessageEditing.canEdit(message, session.uid)) {
                {
                    stopRecording()
                    viewModel.startEditing(message)
                    reactionTarget = null
                }
            } else {
                null
            },
            onDelete = if (MessageDeletion.canDelete(message, session.uid)) {
                {
                    deleteTarget = message
                    reactionTarget = null
                }
            } else {
                null
            },
            onReport = if (ModerationLogic.canReport(message, session.uid)) {
                {
                    stopRecording()
                    val name = session.profileIn(state.chat, message.senderId)?.displayName ?: "this person"
                    viewModel.startReport(ReportTarget(chatId, message.senderId, name, message.id))
                    reactionTarget = null
                }
            } else {
                null
            },
            onDismiss = { reactionTarget = null },
        )
    }
    MessageMenuOverlay(menu, menuTarget)

    selectableText?.let { text ->
        SelectMessageTextDialog(text, onDismiss = { selectableText = null })
    }

    deleteTarget?.let { message ->
        DeleteForEveryoneDialog(
            message,
            onDelete = {
                viewModel.deleteForEveryone(message, myName)
                deleteTarget = null
            },
            onDismiss = { deleteTarget = null },
        )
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

    if (isChoosingEffect) {
        val me = session.profileIn(state.chat, session.uid)
        EffectPickerSheet(
            text = viewModel.draft.formatted,
            start = viewModel.draft.effect,
            colors = threadBubbleColors(me?.avatarColor, me?.bubbleTextColor, outgoing = true),
            onSend = {
                isChoosingEffect = false
                viewModel.send(it)
            },
            onClose = { isChoosingEffect = false },
        )
    }

    viewModel.gifPicker?.let { picker ->
        GifPickerSheet(picker, onPicked = viewModel::sendGif, onClose = viewModel::closeGifs)
    }

    viewerTarget?.let { target ->
        CoveringBothPanes { MediaViewer(target, onClose = { viewedMessageId = null }) }
    }
    }
}

/** Takes the place of the message box once the user can't use this chat any more. */
@Composable
private fun AccessLostNotice() {
    Surface(color = MaterialTheme.colorScheme.surfaceVariant, modifier = Modifier.fillMaxWidth()) {
        Text(
            "You're no longer in this chat, so you can't send or get messages here.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier
                .padding(16.dp)
                .semantics { liveRegion = LiveRegionMode.Polite },
        )
    }
}

/** The chat's name, with the person's photo in front in a one-to-one chat. */
@Composable
private fun ThreadTitle(chat: Chat?, session: SessionState, titleFor: (Chat) -> String) {
    val title = chat?.let(titleFor) ?: "Chat"
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (chat != null && !chat.isGroup) {
            val other = otherMember(chat, session)
            AvatarCircle(title, other?.avatarColor ?: AvatarPalette.colors.first(), 28, other?.photoURL)
        }
        Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Centered date line above the first message of a day. */
@Composable
private fun DayDivider(title: String) {
    Box(Modifier.fillMaxWidth().padding(vertical = 6.dp), contentAlignment = Alignment.Center) {
        Text(
            title,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.photoChip().semantics { heading() },
        )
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

@Composable
private fun MessageBubble(
    message: Message,
    outgoing: Boolean,
    senderName: String,
    showSender: Boolean,
    /** Null until the sender's profile has loaded. */
    senderColorHex: String?,
    /** Null for Auto. */
    senderTextColorHex: String?,
    senderPhotoURL: String?,
    statusText: String?,
    currentUid: String,
    menuOpen: Boolean,
    onLongPress: () -> Unit,
    onMenuTarget: (MessageMenuTarget) -> Unit,
    onOpenMedia: () -> Unit,
    onInspect: (TapbackAggregate) -> Unit,
    effect: RowEffect?,
    game: GameCardInfo?,
    isBookmarked: Boolean,
) {
    val isOverPhoto = LocalThreadSurface.current.isOverPhoto
    val smallPrint = listOfNotNull(
        BOOKMARKED_LABEL.takeIf { isBookmarked },
        MessageEditing.EDITED_LABEL.takeIf { message.isEdited },
        statusText,
    )
    val hasSmallPrint = smallPrint.isNotEmpty()
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = if (outgoing) Arrangement.End else Arrangement.Start,
        verticalAlignment = Alignment.Bottom,
    ) {
        if (showSender) {
            // Raised to line up with the bubble rather than the small print or the marker's room below it.
            val raised = (if (!hasSmallPrint) 0.dp else if (isOverPhoto) 24.dp else 16.dp) +
                (if (effect == null) 0.dp else EffectMarkerOverhang)
            Box(Modifier.padding(end = 6.dp, bottom = raised)) {
                AvatarCircle(senderName, senderColorHex ?: AvatarPalette.colors.first(), 28, senderPhotoURL)
            }
        }
        Column(
            horizontalAlignment = if (outgoing) Alignment.End else Alignment.Start,
            verticalArrangement = Arrangement.spacedBy(if (isOverPhoto) 2.dp else 0.dp),
        ) {
            if (showSender) {
                Text(
                    senderName,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.photoChip(),
                )
            }
            val colors = threadBubbleColors(senderColorHex, senderTextColorHex, outgoing)
            if (message.hasAttachment) {
                WithSaveButton(message, if (outgoing) SaveButtonPlacement.BEFORE else SaveButtonPlacement.AFTER) {
                    Box(Modifier.messageMenuTarget(menuOpen, onMenuTarget)) {
                        MessageAttachment(message, currentUid, colors, onOpenMedia, onLongPress, game = game)
                    }
                }
            } else {
                val body = rememberMessageText(message, colors.text, background = colors.solid.toRgb(), isHidden = effect?.isHidden == true)
                val hasBubble = body.hasBubble(hasEffect = effect != null)
                WithEffectMarker(
                    effect,
                    onLongPress,
                    Modifier
                        // Room for the marker above the reactions.
                        .padding(bottom = if (effect == null) 0.dp else EffectMarkerOverhang)
                        .messageMenuTarget(menuOpen, onMenuTarget)
                        .effectMotion(effect, side = if (outgoing) 1f else 0f)
                        .widthIn(max = 280.dp),
                ) { bubble ->
                    FormattedMessageText(
                        body,
                        color = colors.text,
                        modifier = bubble
                            .bubbleFill(hasBubble, colors)
                            .messageLongPress(body.hasLinks, onLongPress, effect)
                            .bubblePadding(hasBubble)
                            .invisibleInk(effect, colors.text),
                    )
                }
            }
            Column(horizontalAlignment = if (outgoing) Alignment.End else Alignment.Start) {
                ReactionCounts(
                    message,
                    currentUid,
                    onInspect,
                    Modifier.widthIn(max = 280.dp).padding(top = 2.dp, bottom = if (isOverPhoto) 2.dp else 0.dp),
                )
                if (hasSmallPrint) {
                    Row(Modifier.photoChip(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        smallPrint.forEach {
                            Text(
                                it,
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        }
        if (!outgoing) Spacer(Modifier.weight(1f, fill = false))
    }
}
