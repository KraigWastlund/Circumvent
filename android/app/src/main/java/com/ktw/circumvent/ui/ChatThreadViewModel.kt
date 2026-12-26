package com.ktw.circumvent.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.text.input.TextFieldValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.google.firebase.FirebaseApp
import com.google.firebase.functions.FirebaseFunctionsException
import com.google.firebase.storage.StorageException
import com.ktw.circumvent.data.ChatAccess
import com.ktw.circumvent.data.ChatRepository
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.KlipyClient
import com.ktw.circumvent.data.MediaOutbox
import com.ktw.circumvent.data.MessageDrafts
import com.ktw.circumvent.data.ModerationRepository
import com.ktw.circumvent.data.ServerErrors
import com.ktw.circumvent.data.UserRepository
import com.ktw.circumvent.data.VoiceRecorder
import com.ktw.circumvent.data.isPermissionDenied
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.BackgroundArea
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.SharedListLink
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.model.ThreadStyle
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.ContactInvites
import com.ktw.circumvent.util.ContactPick
import com.ktw.circumvent.util.DirectoryPerson
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.GifResult
import com.ktw.circumvent.util.MediaException
import com.ktw.circumvent.util.MemberSearch
import com.ktw.circumvent.util.MemberSearchState
import com.ktw.circumvent.util.ModerationLogic
import com.ktw.circumvent.util.NewChatPeople
import com.ktw.circumvent.util.PendingText
import com.ktw.circumvent.util.PhoneNumberNormalizer
import com.ktw.circumvent.util.ReportDraft
import com.ktw.circumvent.util.ReportReason
import com.ktw.circumvent.util.ReportTarget
import com.ktw.circumvent.util.MessageDeletion
import com.ktw.circumvent.util.MessageEditing
import com.ktw.circumvent.util.MessagePager
import com.ktw.circumvent.util.TapbackLogic
import com.ktw.circumvent.util.ThreadNames
import com.ktw.circumvent.util.ReadMarker
import com.ktw.circumvent.util.TypingPulse
import com.ktw.circumvent.util.UnreadJump
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

data class ThreadState(
    val chat: Chat? = null,
    /** uid -> when they last typed, from the chat's typing documents. */
    val typingAtEpochMs: Map<String, Long> = emptyMap(),
    val invites: List<GroupInvite> = emptyList(),
    /** The loaded part of the chat, oldest first. */
    val messages: List<Message> = emptyList(),
    val hasOlderMessages: Boolean = false,
    val olderPageCount: Int = 0,
    /** Where the user left off, when they came back to messages they hadn't read. */
    val unread: UnreadJump = UnreadJump(),
    /** The messages can't be read. They are retried, and [messages] keeps what it had. */
    val messagesFailed: Boolean = false,
    /** The first is the one being edited. More only when saving failed during another edit. */
    val editDrafts: List<MessageEditDraft> = emptyList(),
    val error: String? = null,
    /** The user left the group from Group info. */
    val left: Boolean = false,
    /** The server says the user is no longer in this chat, or it is gone. [chat] keeps what it had. */
    val accessLost: Boolean = false,
    /** A background is being prepared, uploaded or removed. */
    val isSavingBackground: Boolean = false,
    /** The member being removed from the group. */
    val removingUid: String? = null,
    /** Group info (or Chat info), while it is open. */
    val info: ChatInfoState? = null,
    /** The report screen, while it is open. */
    val report: ReportDraft? = null,
    val nowEpochMs: Long = System.currentTimeMillis(),
)

class ChatThreadViewModel(
    private val chatId: String,
    private val currentUid: String,
    private val chats: ChatRepository = ChatRepository(),
    private val users: UserRepository = UserRepository(),
    private val moderation: ModerationRepository = ModerationRepository(),
    drafts: MessageDrafts = MessageDrafts.shared,
) : ViewModel() {
    private val _state = MutableStateFlow(ThreadState())
    val state: StateFlow<ThreadState> = _state.asStateFlow()
    private val savedDraft = drafts.open(currentUid, chatId)
    val draft = ComposerDraft().apply { set(savedDraft.text, savedDraft.effect) }

    /** Confetti and so on, playing or waiting to. */
    val effects = MessageEffects()

    /** Here so that a recording goes on when the phone is turned. */
    val recorder by lazy { VoiceRecorder.of(FirebaseApp.getInstance().applicationContext, viewModelScope) }

    /** The GIF picker, while it is open. */
    var gifPicker by mutableStateOf<GifPicker?>(null)
        private set
    /** A photo to position before it becomes the background. Nothing is uploaded until then. */
    var pickedBackground by mutableStateOf<PickedBackground?>(null)
        private set
    /** The draft in the formatting editor, while that is open. */
    var formatEditor by mutableStateOf<FormattedTextEditor?>(null)
        private set
    /** The chat's shared lists, while they are open. */
    var sharedLists by mutableStateOf<SharedLists?>(null)
        private set
    /** The games whose cards show. */
    val games by lazy { ChatGames(chatId, currentUid, viewModelScope) }

    /** The game on the screen, while that is open. */
    var openGame by mutableStateOf<OpenGame?>(null)
        private set
    private var isStartingGame = false

    /** Play Again. It opens the next game in place of the last, unless that was closed meanwhile. */
    val rematches by lazy {
        Rematches(games) { from, kind, started ->
            if (openGame === from && isOnScreen) {
                closeGame()
                openGame(started.gameId, kind, started.today)
            }
        }
    }
    private val typing = TypingPulse()
    private val readMarker = ReadMarker(currentUid)
    private var ticker: Job? = null
    private var searchJob: Job? = null

    /** The chat is on screen: not in the background and not behind the lock screen. */
    private var isOnScreen = false
    private val pager = MessagePager(
        scope = viewModelScope,
        listen = { range, onChange ->
            chats.listenToMessages(
                chatId,
                range,
                viewModelScope,
                onProblem = { problem -> _state.update { it.copy(messagesFailed = problem != null) } },
                onChange = onChange,
            )
        },
        onChange = { loaded ->
            _state.update {
                it.copy(
                    messages = loaded.messages,
                    hasOlderMessages = loaded.hasOlder,
                    olderPageCount = loaded.olderPageCount,
                    unread = it.unread.messagesChanged(loaded.messages, loaded.hasOlder, currentUid),
                )
            }
        },
    )

    init {
        viewModelScope.launch {
            chats.observeChat(chatId)
                .onEach { reading ->
                    _state.update { it.withAccessLost(ChatAccess.isLost(it.accessLost, reading, currentUid)) }
                }
                // The listener keeps being attached again, so being added back shows by itself.
                .onCompletion { error ->
                    if (error?.isPermissionDenied == true) _state.update { it.withAccessLost(true) }
                }
                .keepListening()
                .collect { chat ->
                    if (chat != null) {
                        val before = _state.value.chat
                        _state.update {
                            it.copy(chat = chat, info = it.info?.copy(name = it.info.name.followingTitle(chat.title)))
                        }
                        if (before == null) noteUnread()
                        // A new message can show before the chat says there is one. Not for other
                        // changes: marking this chat unread beside it has to stay.
                        if (before == null || before.lastMessageAtEpochMs != chat.lastMessageAtEpochMs) markRead()
                    }
                }
        }
        pager.start()
        viewModelScope.launch {
            // Once typing pauses. Leaving the chat or the app saves right away.
            snapshotFlow { currentDraft to currentEffect }.collectLatest {
                delay(DRAFT_SAVE_DELAY_MS)
                saveDraft()
            }
        }
        viewModelScope.launch {
            chats.observeInvites(chatId).keepListening()
                .collect { invites -> _state.update { it.copy(invites = invites) } }
        }
        viewModelScope.launch {
            chats.observeTyping(chatId).keepListening()
                .collect { typingAt -> _state.update { it.copy(typingAtEpochMs = typingAt) } }
        }
        ticker = viewModelScope.launch {
            while (isActive) {
                delay(1_000)
                _state.update { it.copy(nowEpochMs = System.currentTimeMillis()) }
            }
        }
    }

    /** Loads the messages before the oldest loaded one, unless that is already happening. */
    fun loadOlderMessages() = pager.loadOlder()

    fun onDraftChanged(value: String) {
        if (value.isBlank()) {
            clearTyping()
            return
        }
        if (!typing.typed()) return
        viewModelScope.launch {
            runCatching { chats.setTyping(chatId, currentUid, true) }
        }
    }

    /** While the formatting editor is open, the message box still has what was there before. */
    private val currentDraft: FormattedText get() = formatEditor?.text ?: draft.formatted

    private val currentEffect: MessageEffect? get() = formatEditor.let { if (it == null) draft.effect else it.effect }

    private fun saveDraft() = savedDraft.save(currentDraft, currentEffect)

    /** Sends the text and the picked photos in the message box, with the effect chosen in the formatting editor, if any. */
    fun send() = send(draft.effect)

    fun send(effect: MessageEffect?) {
        val limit = MessageEditing.limitText(draft.formatted)
        _state.update { it.copy(error = limit) }
        if (limit != null) return
        if (draft.text.isBlank()) {
            MediaOutbox.shared.sendStaged(chatId, currentUid, text = null)
            return
        }
        val plainNames = draft.plainNames
        val mentions = draft.mentionsIn(draft.text)
        send(draft.take(), effect, mentions, plainNames)
    }

    private fun send(
        message: FormattedText,
        effect: MessageEffect?,
        mentions: Map<String, String>,
        plainNames: Set<String>,
    ) {
        clearTyping()
        // Right away, so that a sent message can't come back as a draft.
        saveDraft()
        if (MediaOutbox.shared.hasStaged(chatId)) {
            // If it can't be sent, it stays in the chat with Retry, like the photos.
            MediaOutbox.shared.sendStaged(chatId, currentUid, PendingText(message, effect, mentions))
            return
        }
        viewModelScope.launch {
            runCatching { chats.sendText(chatId, currentUid, message, effect, mentions) }
                .onFailure { error ->
                    // The box can be behind the formatting editor, which would replace what is put in it.
                    closeFormatEditor()
                    draft.putBack(message, effect, plainNames)
                    _state.update { it.copy(error = ChatAccess.errorText("send that message", error)) }
                }
        }
    }

    fun openFormatEditor() {
        if (formatEditor == null) formatEditor = FormattedTextEditor(draft.formatted, draft.effect)
    }

    /** Closes the editor without sending. Its words, formatting and effect become the draft. */
    fun closeFormatEditor() {
        val editor = formatEditor ?: return
        formatEditor = null
        draft.set(editor.text, editor.effect)
    }

    fun sendFormatted() {
        val editor = formatEditor ?: return
        val message = editor.text
        if (message.text.isBlank() || MessageEditing.limitText(message) != null) return
        val plainNames = draft.plainNames
        val mentions = draft.mentionsIn(message.text)
        formatEditor = null
        draft.set(FormattedText.plain(""))
        _state.update { it.copy(error = null) }
        send(message, editor.effect, mentions, plainNames)
    }

    fun openGifs() {
        if (gifPicker == null) gifPicker = KlipyClient.shared?.let { GifPicker(it, viewModelScope) }
    }

    fun closeGifs() {
        gifPicker?.close()
        gifPicker = null
    }

    /** Sends a GIF from the picker and closes it. The draft stays in the message box. */
    fun sendGif(gif: GifResult) {
        // Already closed by a first tap.
        val picker = gifPicker ?: return
        closeGifs()
        picker.reportShare(gif)
        _state.update { it.copy(error = null) }
        viewModelScope.launch {
            runCatching { chats.sendGif(chatId, currentUid, gif.full) }
                .onFailure { error ->
                    _state.update { it.copy(error = ChatAccess.errorText("send that GIF", error)) }
                }
        }
    }

    fun toggleReaction(message: Message, tapped: Tapback) {
        // It may have been deleted while the emoji picker was open.
        if (_state.value.messages.any { it.id == message.id && it.isDeleted }) return
        val next = TapbackLogic.toggled(message.tapbacks[currentUid], tapped)
        viewModelScope.launch {
            runCatching { chats.setReaction(chatId, message.id, currentUid, next) }
                .onFailure { error ->
                    _state.update { it.copy(error = ChatAccess.errorText("save that reaction", error)) }
                }
        }
        // By itself, so a count that can't be saved never keeps a reaction from being sent.
        if (next != null) viewModelScope.launch { runCatching { users.countReaction(currentUid, next) } }
    }

    fun startEditing(message: Message) {
        val draft = MessageEditDraft(message, MessageEditing.startingText(message))
        _state.update { it.copy(editDrafts = listOf(draft) + it.editDrafts) }
    }

    fun cancelEditing() {
        _state.update { it.copy(editDrafts = it.editDrafts.drop(1)) }
    }

    /** Closes the editor right away; it opens again with what was typed if saving fails. */
    fun saveEdit() {
        val current = _state.value
        val draft = current.editDrafts.firstOrNull() ?: return
        val message = draft.message
        val newText = draft.editor.text.trimmed()
        val effect = draft.editor.effect
        if (!MessageEditing.canSave(newText, message, effect)) return
        val preview = MessageEditing.chatPreviewAfterEditing(message, newText.text, current.messages, current.chat)
        _state.update { it.copy(editDrafts = it.editDrafts.drop(1), error = null) }
        viewModelScope.launch {
            runCatching { chats.editText(message, newText, effect, preview) }.onFailure {
                val failed = MessageEditDraft(message, newText, effect, "Couldn't save your edit. Try again.")
                _state.update { it.copy(editDrafts = it.editDrafts + failed) }
            }
        }
    }

    /** @param myName Shown in the chat list if this was the latest message. */
    fun deleteForEveryone(message: Message, myName: String?) {
        val current = _state.value
        // Already deleted from another device while the question was on screen.
        if (current.messages.any { it.id == message.id && it.isDeleted }) return
        val preview = MessageDeletion.chatPreviewAfterDeleting(message, current.messages, current.chat, myName)
        _state.update { it.copy(error = null) }
        viewModelScope.launch {
            // Leaving the chat meanwhile must not keep the message's files from being removed.
            withContext(NonCancellable) {
                runCatching { chats.deleteForEveryone(message, currentUid, preview) }
                    .onFailure { _state.update { it.copy(error = "Couldn't delete that message. Try again.") } }
            }
        }
    }

    fun setMuted(muted: Boolean) {
        updateInfo { it.copy(error = null) }
        viewModelScope.launch {
            runCatching { chats.setMuted(chatId, currentUid, muted) }.onFailure {
                val action = if (muted) "mute" else "unmute"
                _state.update { it.withInfoError("Couldn't $action notifications. Please try again.") }
            }
        }
    }

    /** The user opened the chat or came back to the app with it open. */
    fun cameOnScreen() {
        isOnScreen = true
        noteUnread()
        markRead()
    }

    fun wentOffScreen() {
        isOnScreen = false
        saveDraft()
    }

    /** Before [markRead], which moves on what was read. */
    private fun noteUnread() {
        _state.value.chat?.let { effects.opened(it.lastReadAtEpochMs[currentUid]) }
        _state.update {
            val chat = it.chat ?: return
            val unread = it.unread.cameBack(chat.lastReadAtEpochMs[currentUid], System.currentTimeMillis())
            it.copy(unread = unread.messagesChanged(it.messages, it.hasOlderMessages, currentUid))
        }
    }

    /** The user has been where they left off. */
    fun unreadVisited() {
        _state.update { it.copy(unread = it.unread.visited()) }
    }

    /**
     * Only while the chat is on screen: a message that arrives just after the phone is locked
     * hasn't been read. And only once what was unread has been noted, which needs the chat.
     * Writes nothing when there is nothing to mark; see [ReadMarker].
     */
    fun markRead() {
        val current = _state.value
        val chat = current.chat ?: return
        if (!isOnScreen) return
        val mark = readMarker.next(chat, current.messages) ?: return
        viewModelScope.launch {
            runCatching { chats.markRead(chatId, currentUid) }.onFailure { readMarker.failed(mark) }
        }
    }

    /** Writes nothing when this device hasn't said that the user is typing. */
    fun clearTyping() {
        if (!typing.stopped()) return
        viewModelScope.launch {
            runCatching { chats.setTyping(chatId, currentUid, false) }
        }
    }

    /**
     * The chat listener shows the new style right away, and the old one again if the server
     * refuses it.
     */
    fun setThreadStyle(style: ThreadStyle) {
        if (style == _state.value.chat?.threadStyle) return
        updateInfo { it.copy(error = null) }
        viewModelScope.launch {
            runCatching { chats.setThreadStyle(chatId, style) }.onFailure {
                _state.update { it.withInfoError("Couldn't change the thread style. Please try again.") }
            }
        }
    }

    /**
     * What this person is called in this chat; blank goes back to the name on their profile. Shows
     * right away, and is undone if the server refuses it.
     */
    fun setDisplayName(entered: String) {
        val name = ThreadNames.known(entered)
        if (!ThreadNames.isValid(entered)) return
        if (name == ThreadNames.known(_state.value.chat?.memberDisplayNames?.get(currentUid))) return
        updateInfo { it.copy(error = null) }
        viewModelScope.launch {
            runCatching { chats.setDisplayName(chatId, currentUid, name) }.onFailure {
                _state.update { it.withInfoError("Couldn't change your Display Name. Please try again.") }
            }
        }
    }

    /** Opens the positioning screen with the photo that [read] gets. */
    fun pickBackground(read: suspend () -> PickedBackground) = changeBackground {
        val picked = read()
        // Unless Chat info was closed meanwhile.
        if (_state.value.info != null) pickedBackground = picked
    }

    fun cancelPickedBackground() {
        pickedBackground = null
    }

    /** @param area Null when the photo was left centered. */
    fun setPickedBackground(area: BackgroundArea?) {
        val picked = pickedBackground ?: return
        pickedBackground = null
        changeBackground { chats.setBackground(chatId, picked.jpeg, area) }
    }

    fun removeBackground() = changeBackground { chats.removeBackground(chatId) }

    private fun changeBackground(change: suspend () -> Unit) {
        if (_state.value.isSavingBackground) return
        _state.update { it.copy(isSavingBackground = true, info = it.info?.copy(error = null)) }
        viewModelScope.launch {
            // Leaving the chat meanwhile must not leave an unused photo behind.
            withContext(NonCancellable) {
                runCatching { change() }.onFailure { error ->
                    val denied = error.isPermissionDenied ||
                        (error as? StorageException)?.errorCode == StorageException.ERROR_NOT_AUTHORIZED
                    // Firebase's own messages are too technical.
                    val message = (error as? MediaException)?.message ?: "Check your connection and try again."
                    _state.update { it.withInfoError(ChatAccess.errorText("change the background", denied, message)) }
                }
            }
            _state.update { it.copy(isSavingBackground = false) }
        }
    }

    /** @param link Opens only this list, from the thread line about it. */
    fun openLists(link: SharedListLink? = null) {
        if (sharedLists == null) sharedLists = SharedLists(link, SharedListSource(chatId, currentUid, viewModelScope))
    }

    fun closeLists() {
        sharedLists?.stop()
        sharedLists = null
    }

    /**
     * Posts the game's card and opens it, or opens today's if the chat has its one of the day already.
     * Opens nothing when the person went on to something else ([canOpen]) meanwhile.
     */
    fun startGame(kind: GameKind, canOpen: () -> Boolean) {
        if (isStartingGame) return
        isStartingGame = true
        _state.update { it.copy(error = null) }
        viewModelScope.launch {
            try {
                val started = games.source.start(chatId, kind)
                if (isOnScreen && canOpen()) openGame(started.gameId, kind, started.today)
            } catch (error: GameException) {
                _state.update { it.copy(error = error.message) }
            }
            isStartingGame = false
        }
    }

    /** @param today Set when a new game was asked for and this is the one the chat already has today. */
    fun openGame(gameId: String, kind: GameKind, today: TodaysGame? = null) {
        if (openGame == null) openGame = games.open(gameId, kind, today)
    }

    fun closeGame() {
        openGame?.stop()
        openGame = null
    }

    fun openInfo() {
        _state.update { it.copy(info = it.chat?.let { chat -> ChatInfoState(GroupNameField(chat.title)) }) }
    }

    fun onGroupNameChanged(value: String) {
        updateInfo { it.copy(name = it.name.copy(text = value)) }
    }

    fun onInvitePhoneChanged(value: String) {
        updateInfo { it.copy(phone = value) }
    }

    /**
     * Closes Group info, saving a changed name first. The screen stays open with the error if that
     * fails. A slow save (such as with no connection) doesn't hold the screen: it closes after
     * [NAME_SAVE_WAIT_MS] or on a second Back, and a later failure shows in the chat.
     */
    fun closeInfo(profiles: Map<String, PublicProfile>) {
        val chat = _state.value.chat
        val info = _state.value.info ?: return
        // Leaving ends by closing the chat, or by showing here why it failed.
        if (info.isLeaving) return
        val title = if (chat != null && chat.isGroup && info.name.isChanged && !info.name.isSaving) {
            ChatIdentity.resolvedGroupTitle(info.name.text, ChatIdentity.memberNamesForDefaultTitle(chat, profiles))
        } else {
            null
        }
        if (title == null || title == chat?.title) {
            _state.update { it.copy(info = null) }
            return
        }
        val saving = info.name.copy(isSaving = true)
        updateInfo { it.copy(name = saving, error = null) }
        viewModelScope.launch {
            delay(NAME_SAVE_WAIT_MS)
            _state.update { it.closingInfoAfterSave(saving) }
        }
        viewModelScope.launch {
            runCatching { chats.renameGroup(chatId, title) }
                .onSuccess { _state.update { it.closingInfoAfterSave(saving) } }
                .onFailure { _state.update { it.withFailedNameSave(saving, title) } }
        }
    }

    private fun updateInfo(change: (ChatInfoState) -> ChatInfoState) {
        _state.update { it.copy(info = it.info?.let(change)) }
    }

    /** Searches once typing pauses. */
    fun onSearchChanged(value: String) {
        val info = _state.value.info ?: return
        if (info.search.query == value) return
        searchJob?.cancel()
        updateSearch { it.typing(value) }
        val query = MemberSearch.searchableQuery(value) ?: return
        searchJob = viewModelScope.launch {
            delay(MemberSearch.DEBOUNCE_MS)
            updateSearch { it.searching() }
            try {
                val people = chats.searchPeople(query)
                updateSearch { it.found(query, people) }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                updateSearch { it.failed(query, ServerErrors.searchText(error)) }
            }
        }
    }

    fun invite(person: DirectoryPerson) {
        val search = _state.value.info?.search ?: return
        if (search.invitingUid != null) return
        updateSearch { it.copy(invitingUid = person.uid, status = null, error = null) }
        viewModelScope.launch {
            runCatching { chats.invite(chatId, person.uid) }
                .onSuccess { updateSearch { it.copy(status = "Invited ${person.displayName}.") } }
                .onFailure { error ->
                    val message = ServerErrors.text(error, INVITE_FAILED)
                    when {
                        // Group info was closed meanwhile, so it shows in the chat.
                        _state.value.info == null -> _state.update { it.withInfoError(message) }
                        ServerErrors.isAlreadyMember(error) -> updateSearch { it.copy(status = message) }
                        else -> updateSearch { it.copy(error = message) }
                    }
                }
            updateSearch { if (it.invitingUid == person.uid) it.copy(invitingUid = null) else it }
        }
    }

    private fun updateSearch(change: (MemberSearchState) -> MemberSearchState) {
        updateInfo { it.copy(search = change(it.search)) }
    }

    /** Invites the people that [read] gets from the contact picker. */
    fun inviteContacts(ownPhone: String?, read: suspend () -> List<ContactPick>) {
        val before = _state.value.info?.contacts ?: return
        val chat = _state.value.chat ?: return
        if (before.isWorking) return
        updateContacts { it.working() }
        viewModelScope.launch {
            val picks = try {
                read()
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                updateContacts { it.failed("Couldn't read that contact. Type the number in instead.") }
                return@launch
            }
            val result = before.inviting(
                picks = picks,
                ownPhone = ownPhone,
                chat = chat,
                invites = _state.value.invites,
                lookup = users::lookupPhone,
                invite = { uid -> chats.invite(chatId, uid) },
                errorText = { ServerErrors.text(it, "Check your connection and try again.") },
            )
            if (_state.value.info != null) {
                updateContacts { result }
            } else if (result.error != null) {
                // Group info was closed meanwhile, so it shows in the chat.
                _state.update { it.withInfoError(result.error) }
            }
        }
    }

    fun removeInvitee(e164: String) = updateContacts { it.removingInvitee(e164) }

    private fun updateContacts(change: (ContactInvites) -> ContactInvites) {
        updateInfo { it.copy(contacts = change(it.contacts)) }
    }

    fun inviteByPhone() {
        val info = _state.value.info ?: return
        if (info.isInviting) return
        val e164 = PhoneNumberNormalizer.normalize(info.phone)
        if (e164 == null) {
            updateInfo { it.copy(error = "Enter a valid phone number.", inviteStatus = null) }
            return
        }
        updateInfo { it.copy(isInviting = true, error = null, inviteStatus = null) }
        viewModelScope.launch {
            runCatching {
                val lookup = users.lookupPhone(e164)
                if (lookup != null) chats.invite(chatId, lookup.uid)
                lookup
            }.onSuccess { lookup ->
                if (lookup == null) {
                    _state.update { it.withInfoError(users.notRegisteredMessage(e164)) }
                } else {
                    updateInfo { it.copy(phone = "", inviteStatus = "Invited ${lookup.displayName}.") }
                }
            }.onFailure { error ->
                _state.update { it.withInfoError(ServerErrors.text(error, INVITE_FAILED)) }
            }
            updateInfo { it.copy(isInviting = false) }
        }
    }

    fun startReport(target: ReportTarget) {
        _state.update { it.copy(report = ReportDraft(target)) }
    }

    fun onReportReason(reason: ReportReason) = updateReport { it.copy(reason = reason) }

    fun onReportNote(note: String) = updateReport { it.copy(note = note) }

    fun closeReport() {
        _state.update { it.copy(report = null) }
    }

    fun sendReport() {
        val report = _state.value.report ?: return
        val reason = report.reason ?: return
        if (!report.canSend) return
        updateReport { it.copy(isSending = true, error = null) }
        viewModelScope.launch {
            val problem = runCatching { moderation.report(report.target, reason, report.note) }.exceptionOrNull()
                ?.let { ServerErrors.text(it, "Something went wrong. Try again.") }
            updateReport { it.copy(isSending = false, isSent = problem == null, error = problem) }
        }
    }

    private fun updateReport(change: (ReportDraft) -> ReportDraft) {
        _state.update { it.copy(report = it.report?.let(change)) }
    }

    /** The chat listener takes them off the list. [name] is for the error. */
    fun removeMember(uid: String, name: String) {
        val current = _state.value
        val chat = current.chat ?: return
        if (current.removingUid != null || current.info?.isLeaving == true) return
        // They may have left while the question was on screen.
        if (!ModerationLogic.canRemove(uid, chat, currentUid)) return
        _state.update { it.copy(removingUid = uid, info = it.info?.copy(error = null)) }
        viewModelScope.launch {
            runCatching { chats.removeMember(chatId, uid) }.onFailure { error ->
                val message = ChatAccess.errorText(
                    "remove $name",
                    error.isPermissionDenied,
                    "Check your connection and try again.",
                )
                _state.update { it.withInfoError(message) }
            }
            _state.update { it.copy(removingUid = null) }
        }
    }

    fun leave() {
        val chat = _state.value.chat ?: return
        val info = _state.value.info ?: return
        if (info.isLeaving || info.name.isSaving || _state.value.removingUid != null) return
        updateInfo { it.copy(isLeaving = true, error = null) }
        // Afterwards the server no longer allows it.
        clearTyping()
        viewModelScope.launch {
            runCatching { chats.leaveGroup(chat, currentUid) }
                .onSuccess { _state.update { it.copy(left = true) } }
                .onFailure { _state.update { it.withFailedLeave() } }
            if (_state.value.left) {
                draft.set(FormattedText.plain(""))
                saveDraft()
                MediaOutbox.shared.unstageAll(chatId)
            }
        }
    }

    override fun onCleared() {
        ticker?.cancel()
        pager.stop()
        saveDraft()
        super.onCleared()
    }

    companion object {
        private const val DRAFT_SAVE_DELAY_MS = 500L
        private const val NAME_SAVE_WAIT_MS = 3_000L
        private const val INVITE_FAILED = "Couldn't send the invite. Check your connection and try again."

        fun factory(chatId: String, currentUid: String) = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T =
                ChatThreadViewModel(chatId, currentUid) as T
        }
    }
}

data class NewChatState(
    val groupName: String = "",
    val people: NewChatPeople = NewChatPeople(),
    val error: String? = null,
    val isWorking: Boolean = false,
    val createdChatId: String? = null,
) {
    fun canStart(phoneInput: String): Boolean = !isWorking && people.canStart(phoneInput)
}

class NewChatViewModel(
    private val currentUid: String,
    private val currentPhone: String,
    private val users: UserRepository = UserRepository(),
    private val chats: ChatRepository = ChatRepository(),
) : ViewModel() {
    private val _state = MutableStateFlow(NewChatState())
    val state: StateFlow<NewChatState> = _state.asStateFlow()

    /** The phone number box, with its cursor. See [PhoneNumberField] for why it isn't in [state]. */
    var phone by mutableStateOf(TextFieldValue())
        private set

    fun onPhoneChanged(value: TextFieldValue) {
        // Moving the cursor comes here too, and shouldn't hide an error.
        if (value.text != phone.text) _state.update { it.copy(error = null) }
        phone = value
    }

    fun onGroupNameChanged(value: String) {
        _state.update { it.copy(groupName = value) }
    }

    /** Adds the typed number to the chat, or to the people to invite. */
    fun addTypedNumber() = work { addTyped() }

    /** Adds the people that [read] gets from the contact picker. */
    fun addContacts(read: suspend () -> List<ContactPick>) = work {
        val picks = try {
            read()
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            showError("Couldn't read that contact. Type the number in instead.")
            return@work
        }
        val added = _state.value.people.addingPicks(picks, currentPhone, users::lookupPhone)
        _state.update { it.copy(people = added.people, error = added.error) }
    }

    fun removeRecipient(uid: String) {
        _state.update { it.copy(people = it.people.removingRecipient(uid), error = null) }
    }

    fun removeInvitee(e164: String) {
        _state.update { it.copy(people = it.people.removingInvitee(e164)) }
    }

    fun showError(message: String) {
        _state.update { it.copy(error = message) }
    }

    /**
     * Starts the chat. A number still in the box is added first, so it doesn't need its own tap on
     * Add; if that person can't be in the chat, it stops there to show why. [displayName] is the
     * current user's, for the name of a group created without one.
     */
    fun create(displayName: String?) = work {
        if (phone.text.isNotEmpty() && !addTyped()) return@work
        val people = _state.value.people
        people.sizeError?.let {
            showError(it)
            return@work
        }
        runCatching {
            chats.openOrCreateChat(currentUid, displayName, people.recipients, _state.value.groupName)
        }.onSuccess { chat ->
            _state.update { it.copy(createdChatId = chat.id) }
        }.onFailure { error ->
            // Only groups are created by a server function; other errors already say what to do.
            val problem = if (error is FirebaseFunctionsException) {
                ServerErrors.text(error, "Couldn't create the group. Try again.")
            } else {
                error.message
            }
            _state.update { it.copy(error = problem) }
        }
    }

    /** True when the typed person is now in the chat. */
    private suspend fun addTyped(): Boolean {
        val input = phone.text
        val added = _state.value.people.addingTyped(input, currentPhone, users::lookupPhone)
        _state.update { it.copy(people = added.people, error = added.error) }
        if (added.clearsInput && phone.text == input) phone = TextFieldValue()
        return added.inChat
    }

    /** Runs one thing at a time. The screen's buttons are off while [NewChatState.isWorking]. */
    private fun work(block: suspend () -> Unit) {
        if (_state.value.isWorking) return
        _state.update { it.copy(isWorking = true, error = null) }
        viewModelScope.launch {
            block()
            _state.update { it.copy(isWorking = false) }
        }
    }

    companion object {
        fun factory(uid: String, phone: String) = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T =
                NewChatViewModel(uid, phone) as T
        }
    }
}
