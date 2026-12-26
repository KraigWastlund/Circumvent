package com.ktw.circumvent.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.google.firebase.auth.FirebaseAuth
import com.ktw.circumvent.data.AvatarImages
import com.ktw.circumvent.data.BirthdayRepository
import com.ktw.circumvent.data.BookmarkRepository
import com.ktw.circumvent.data.ChatKeys
import com.ktw.circumvent.data.ChatRepository
import com.ktw.circumvent.data.GemMoves
import com.ktw.circumvent.data.HuntWords
import com.ktw.circumvent.data.MediaOutbox
import com.ktw.circumvent.data.MessageDrafts
import com.ktw.circumvent.data.ModerationRepository
import com.ktw.circumvent.data.PinnedChatsRepository
import com.ktw.circumvent.data.PublicProfileListeners
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.ServerErrors
import com.ktw.circumvent.data.SprintMoves
import com.ktw.circumvent.data.SudokuBoards
import com.ktw.circumvent.data.UserRepository
import com.ktw.circumvent.data.followUnreadCounts
import com.ktw.circumvent.data.keepAsking
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.Birthday
import com.ktw.circumvent.model.Bookmark
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.PinnedChats
import com.ktw.circumvent.model.ProfileEdit
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.UserProfile
import com.ktw.circumvent.model.publicCard
import com.ktw.circumvent.push.PushNotifications
import com.ktw.circumvent.util.AccountDeletion
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.UnreadSpan
import com.ktw.circumvent.util.shownIn
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

data class SessionState(
    val uid: String? = null,
    val phoneNumber: String? = null,
    val profile: UserProfile? = null,
    /** True once it is known whether there is a profile. */
    val profileLoaded: Boolean = false,
    /** Why the profile can't be read. It is retried. */
    val profileError: String? = null,
    val chats: List<Chat> = emptyList(),
    /** True once the chats have been read this sign-in. */
    val chatsLoaded: Boolean = false,
    /** Why the chats can't be read. They are retried, and [chats] keeps what it had. */
    val chatsError: String? = null,
    /** Pull to refresh or Try Again is running. */
    val isRefreshing: Boolean = false,
    val invites: List<GroupInvite> = emptyList(),
    /** Chat id of the invite being answered. */
    val answeringInvite: String? = null,
    val inviteError: String? = null,
    val publicProfiles: Map<String, PublicProfile> = emptyMap(),
    /** People the user blocked, oldest first. */
    val blockedUids: List<String> = emptyList(),
    /** The person being blocked or unblocked. */
    val changingBlockUid: String? = null,
    val error: String? = null,
    val isSavingProfile: Boolean = false,
    val isUpdatingPhoto: Boolean = false,
    val isSigningOut: Boolean = false,
    val accountDeletion: AccountDeletion = AccountDeletion.Idle,
    /** Shown in a dialog, whatever screen is open. */
    val notice: String? = null,
    val pendingChatId: String? = null,
    /** Newest first. Null until they have been read. */
    val bookmarks: List<Bookmark>? = null,
    /** Why the bookmarks can't be read. They are retried, and [bookmarks] keeps what it had. */
    val bookmarksError: String? = null,
    /** The bookmarked message to show in its chat, until the chat has gone to it. */
    val openingBookmark: Bookmark? = null,
    val pins: PinnedChats = PinnedChats(),
    /** The latest count for each pinned chat that was unread while in view. */
    val unreadCounts: Map<UnreadSpan, Int> = emptyMap(),
) {
    val bookmarkedIds: Set<String> by lazy { bookmarks.orEmpty().mapTo(HashSet()) { it.messageId } }

    val isSignedIn: Boolean get() = !uid.isNullOrBlank()
    val needsProfileSetup: Boolean get() = isSignedIn && profileLoaded && profile == null

    /**
     * Only while the profile is still there. After that, going back would mean an app without a
     * profile.
     */
    val canCancelAccountDeletion: Boolean get() = accountDeletion is AccountDeletion.Failed && profile != null

    /** The server has no profile. Until it's known why, the app shows that it is loading. */
    fun withMissingProfile(): SessionState = copy(profile = null, profileLoaded = false)

    /** No profile means a new account, or one that was [deleted] elsewhere or by a deletion that stopped partway. */
    fun withMissingProfileExplained(deleted: Boolean): SessionState = copy(
        profileLoaded = true,
        profileError = null,
        accountDeletion = if (deleted && accountDeletion == AccountDeletion.Idle) {
            AccountDeletion.Unfinished
        } else {
            accountDeletion
        },
    )

    /** Someone's name, color and photo. Your own come from your profile, which is always current. */
    fun profileFor(uid: String?): PublicProfile? =
        if (profile != null && profile.uid == uid) profile.publicCard() else publicProfiles[uid]

    /** The same, but with the name they go by in [chat]. For everything that shows people in a chat. */
    fun profileIn(chat: Chat?, uid: String?): PublicProfile? = profileFor(uid)?.shownIn(chat)

    /** The chat list: without the chats the user deleted from it. */
    val listedChats: List<Chat> by lazy { chats.filterNot { it.isHiddenFor(uid.orEmpty()) } }

    /** The listed chats in the grid at the top, in its order. */
    val pinnedChats: List<Chat> by lazy {
        val listed = listedChats.associateBy { it.id }
        pins.chatIds.mapNotNull(listed::get)
    }

    /** The listed chats below the grid. */
    val unpinnedChats: List<Chat> by lazy {
        val pinned = pins.chatIds.toSet()
        listedChats.filterNot { it.id in pinned }
    }

    /** How many unread messages [chat] has; 0 when it is only marked as unread or they aren't counted yet. */
    fun unreadCount(chat: Chat): Int =
        ReadReceiptLogic.unreadSpan(chat, uid.orEmpty())?.let(unreadCounts::get) ?: 0

    fun withUnreadCount(span: UnreadSpan, count: Int): SessionState =
        copy(unreadCounts = unreadCounts.filterKeys { it.chatId != span.chatId } + (span to count))

    val chatListStatus: ChatListStatus
        get() = when {
            listedChats.isNotEmpty() || invites.isNotEmpty() -> ChatListStatus.LIST
            chatsError != null -> ChatListStatus.FAILED
            !chatsLoaded -> ChatListStatus.LOADING
            else -> ChatListStatus.EMPTY
        }
}

enum class ChatListStatus { LOADING, FAILED, EMPTY, LIST }

class AppViewModel(
    private val auth: FirebaseAuth = FirebaseAuth.getInstance(),
    private val users: UserRepository = UserRepository(),
    private val chats: ChatRepository = ChatRepository(),
    private val moderation: ModerationRepository = ModerationRepository(),
    private val birthdays: BirthdayRepository = BirthdayRepository(),
    private val bookmarks: BookmarkRepository = BookmarkRepository(),
    private val pinnedChats: PinnedChatsRepository = PinnedChatsRepository(),
) : ViewModel() {
    private val _state = MutableStateFlow(
        SessionState(uid = auth.currentUser?.uid, phoneNumber = auth.currentUser?.phoneNumber),
    )
    val state: StateFlow<SessionState> = _state.asStateFlow()

    private var profileJob: Job? = null
    private var chatsJob: Job? = null
    private var invitesJob: Job? = null
    private var refreshJob: Job? = null
    private var blocksJob: Job? = null
    private var bookmarksJob: Job? = null
    private var pinsJob: Job? = null

    private val publicProfileListeners = PublicProfileListeners(viewModelScope, users::observePublicProfile) { uid, profile ->
        _state.update { it.copy(publicProfiles = it.publicProfiles + (uid to profile)) }
    }

    /** Completed when the current chat list listener delivers chats or fails. */
    private var chatsSettled = CompletableDeferred<Unit>()

    private val authListener = FirebaseAuth.AuthStateListener { firebaseAuth ->
        onAuthChanged(firebaseAuth.currentUser?.uid, firebaseAuth.currentUser?.phoneNumber)
    }

    init {
        auth.addAuthStateListener(authListener)
        onAuthChanged(auth.currentUser?.uid, auth.currentUser?.phoneNumber)
    }

    fun titleFor(chat: Chat): String =
        ChatIdentity.displayTitle(chat, _state.value.uid.orEmpty(), _state.value.publicProfiles)

    /**
     * [newPhoto] is the finished JPEG chosen during profile setup. [bubbleTextColor] is null for Auto.
     */
    fun saveProfile(displayName: String, avatarColor: String, bubbleTextColor: String?, newPhoto: ByteArray? = null) {
        val uid = _state.value.uid ?: return
        val phone = _state.value.phoneNumber
        if (phone.isNullOrBlank()) {
            _state.update { it.copy(error = "Your account is missing a verified phone number.") }
            return
        }
        val existing = _state.value.profile
        // Only for a new profile: offline, a later change is queued behind an earlier one.
        if (existing == null && _state.value.isSavingProfile) return
        _state.update { it.copy(isSavingProfile = true, error = null) }
        launchToTheEnd {
            var photoURL: String? = null
            var photoProblem: String? = null
            if (existing == null && newPhoto != null) {
                runCatching { uploadPhoto(uid, newPhoto) }
                    .onSuccess { photoURL = it }
                    .onFailure { photoProblem = it.message.orEmpty() }
            }
            runCatching {
                users.saveProfile(uid, phone, displayName, avatarColor, bubbleTextColor, existing, photoURL)
            }.onSuccess {
                photoProblem?.let { problem ->
                    val notice = "Your profile was saved, but the photo couldn't be uploaded. $problem " +
                        "You can add it later in Settings."
                    updateIfSignedIn(uid) { it.copy(notice = notice) }
                }
            }.onFailure { error ->
                updateIfSignedIn(uid) { it.copy(error = error.message) }
                photoURL?.let { users.deleteProfilePhoto(uid, it) }
            }
            updateIfSignedIn(uid) { it.copy(isSavingProfile = false) }
        }
    }

    /**
     * Saves what was changed in Settings as it closes, unless it closes because of signing out or
     * deleting the account.
     * A failure pops up on the chat list, or wherever the user is by then.
     */
    fun saveProfileAfterClose(edit: ProfileEdit) {
        val session = _state.value
        val uid = session.uid ?: return
        val saved = session.profile ?: return
        if (session.isSigningOut || session.accountDeletion != AccountDeletion.Idle) return
        val changed = edit.appliedTo(saved) ?: return
        val phone = session.phoneNumber
        if (phone.isNullOrBlank()) {
            showNotice("Couldn't save your profile. Your account is missing a verified phone number.")
            return
        }
        launchToTheEnd {
            runCatching {
                users.saveProfile(
                    uid,
                    phone,
                    changed.displayName,
                    changed.avatarColor,
                    changed.bubbleTextColor,
                    saved,
                    chatDisplayName = changed.chatDisplayName,
                )
            }.onSuccess {
                // Not worth an error: saving the birthday again also corrects the name.
                if (changed.displayName != saved.displayName) {
                    runCatching { birthdays.rename(uid, changed.displayName) }
                }
            }.onFailure { error ->
                val notice = "Couldn't save your profile. ${ServerErrors.text(error, "Try again in Settings.")}"
                updateIfSignedIn(uid) { it.copy(notice = notice) }
            }
        }
    }

    fun myBirthdays(uid: String): Flow<Reading<List<Birthday>>> = birthdays.observe(uid)

    /** The screen is closed by then, so a problem pops up wherever the user is. */
    fun saveBirthday(birthday: Birthday) {
        val name = _state.value.profile?.displayName ?: return
        changeBirthday("save") { uid -> save(birthday, uid, name) }
    }

    fun deleteBirthday(birthday: Birthday) {
        val id = birthday.id ?: return
        changeBirthday("delete") { uid -> delete(id, uid) }
    }

    private fun changeBirthday(what: String, change: suspend BirthdayRepository.(String) -> Unit) {
        val uid = _state.value.uid ?: return
        launchToTheEnd {
            runCatching { birthdays.change(uid) }.onFailure {
                val notice = "Couldn't $what your birthday. Try again in Settings."
                updateIfSignedIn(uid) { it.copy(notice = notice) }
            }
        }
    }

    fun updateProfilePhoto(jpeg: ByteArray) = changePhoto { uid, previous ->
        val url = uploadPhoto(uid, jpeg)
        try {
            users.setPhotoURL(uid, url)
        } catch (error: Exception) {
            users.deleteProfilePhoto(uid, url)
            throw error
        }
        previous?.let { users.deleteProfilePhoto(uid, it) }
    }

    fun removeProfilePhoto() = changePhoto { uid, previous ->
        if (previous != null) {
            users.setPhotoURL(uid, null)
            users.deleteProfilePhoto(uid, previous)
        }
    }

    fun showError(message: String) {
        _state.update { it.copy(error = message) }
    }

    /** Pops up on any screen. */
    fun showNotice(message: String) {
        _state.update { it.copy(notice = message) }
    }

    fun dismissNotice() {
        _state.update { it.copy(notice = null) }
    }

    /** Runs [change] with the uid and the current photo, one change at a time. */
    private fun changePhoto(change: suspend (String, String?) -> Unit) {
        val session = _state.value
        val uid = session.uid ?: return
        val profile = session.profile ?: return
        if (session.isUpdatingPhoto) return
        _state.update { it.copy(isUpdatingPhoto = true, error = null) }
        launchToTheEnd {
            val problem = runCatching { change(uid, profile.photoURL) }.exceptionOrNull()?.message
            updateIfSignedIn(uid) { it.copy(isUpdatingPhoto = false, error = problem ?: it.error) }
        }
    }

    /**
     * Not stopped when the app's screen closes: the photo file and the profile that points to it
     * have to end up matching.
     */
    private fun launchToTheEnd(work: suspend () -> Unit) {
        viewModelScope.launch { withContext(NonCancellable) { work() } }
    }

    private suspend fun uploadPhoto(uid: String, jpeg: ByteArray): String =
        users.uploadProfilePhoto(uid, jpeg).also { AvatarImages.insert(it, jpeg) }

    /** Someone may have signed out, or in as someone else, while work was going on. */
    private fun updateIfSignedIn(uid: String, change: (SessionState) -> SessionState) {
        _state.update { if (it.uid == uid) change(it) else it }
    }

    fun signOut(context: android.content.Context) {
        if (_state.value.isSigningOut) return
        _state.update { it.copy(isSigningOut = true) }
        viewModelScope.launch {
            // Offline this would wait for a connection, and signing out with it.
            withTimeoutOrNull(SIGN_OUT_TIMEOUT_MS) {
                PushNotifications.removeTokenForSignOut(context)
            }
            auth.signOut()
        }
    }

    /** Deletes the user's account and signs out. A failure stays on screen with a way to try again. */
    fun deleteAccount() {
        val session = _state.value
        val uid = session.uid ?: return
        if (session.isSigningOut || session.accountDeletion == AccountDeletion.Deleting) return
        _state.update { it.copy(accountDeletion = AccountDeletion.Deleting) }
        launchToTheEnd {
            val error = runCatching { users.deleteMyAccount() }.exceptionOrNull()
            if (error != null && !ServerErrors.isAccountGone(error)) {
                val failed = AccountDeletion.Failed(ServerErrors.deletionText(error))
                updateIfSignedIn(uid) { it.copy(accountDeletion = failed) }
                return@launchToTheEnd
            }
            if (auth.currentUser?.uid != uid) return@launchToTheEnd
            withTimeoutOrNull(SIGN_OUT_TIMEOUT_MS) { PushNotifications.deleteDeviceToken() }
            auth.signOut()
        }
    }

    fun cancelAccountDeletion() {
        _state.update { if (it.canCancelAccountDeletion) it.copy(accountDeletion = AccountDeletion.Idle) else it }
    }

    fun openChatFromNotification(chatId: String) {
        _state.update { it.copy(pendingChatId = chatId) }
    }

    fun consumePendingChatId(): String? {
        val chatId = _state.value.pendingChatId
        if (chatId != null) {
            _state.update { it.copy(pendingChatId = null) }
        }
        return chatId
    }

    /** The chat list shows the result right away, and a problem pops up on any screen. */
    fun setUnread(chatId: String, unread: Boolean) {
        val uid = _state.value.uid ?: return
        viewModelScope.launch {
            runCatching { if (unread) chats.markUnread(chatId, uid) else chats.markRead(chatId, uid) }.onFailure {
                val notice = "Couldn't mark the chat as ${if (unread) "unread" else "read"}. Please try again."
                updateIfSignedIn(uid) { it.copy(notice = notice) }
            }
        }
    }

    /** Keeps the counts of these unread messages current until cancelled. */
    suspend fun followUnread(spans: Flow<Set<UnreadSpan>>) {
        val uid = _state.value.uid ?: return
        followUnreadCounts(spans, observe = { chats.observeUnreadCount(it, uid) }) { span, count ->
            updateIfSignedIn(uid) { it.withUnreadCount(span, count) }
        }
    }

    /** Deletes the chat from the user's own list until its next message. The list shows the result right away. */
    fun hideChat(chatId: String) {
        val uid = _state.value.uid ?: return
        val chat = _state.value.chats.firstOrNull { it.id == chatId } ?: return
        viewModelScope.launch {
            runCatching { chats.hide(chat, uid) }.onFailure {
                updateIfSignedIn(uid) { it.copy(notice = "Couldn't delete the chat. Please try again.") }
            }
        }
    }

    fun unhideChat(chatId: String) {
        val uid = _state.value.uid ?: return
        viewModelScope.launch {
            runCatching { chats.unhide(chatId, uid) }.onFailure {
                updateIfSignedIn(uid) { it.copy(notice = "Couldn't bring the chat back to your list. Please try again.") }
            }
        }
    }

    /** Opening a chat that was deleted from the list, such as from New Chat, brings it back. */
    fun unhideOpenedChat(chatId: String) {
        val uid = _state.value.uid ?: return
        viewModelScope.launch {
            // A notification can open a chat before the chats are read.
            val session = state.first { it.uid != uid || it.chatsLoaded }
            if (session.uid != uid) return@launch
            if (session.chats.any { it.id == chatId && it.isHiddenFor(uid) }) unhideChat(chatId)
        }
    }

    /** The pins listener shows the result right away, and a problem pops up on any screen. */
    fun setPinned(chatId: String, pinned: Boolean) = changePins("${if (pinned) "pin" else "unpin"} the chat") { uid ->
        if (pinned) pin(uid, chatId) else unpin(uid, chatId)
    }

    /** [shownOrder] has the chats in the grid. */
    fun reorderPins(shownOrder: List<String>) {
        val pins = _state.value.pins.reordered(shownOrder)
        // Not only once the listener has it, or the tile would jump back for a moment.
        _state.update { it.copy(pins = pins) }
        changePins("move the pinned chat") { uid -> setOrder(uid, pins.chatIds) }
    }

    fun setPinnedColumns(columns: Int) = changePins("change the layout") { uid -> setColumns(uid, columns) }

    private fun changePins(what: String, change: suspend PinnedChatsRepository.(String) -> Unit) {
        val uid = _state.value.uid ?: return
        viewModelScope.launch {
            runCatching { pinnedChats.change(uid) }.onFailure {
                updateIfSignedIn(uid) { it.copy(notice = "Couldn't $what. Please try again.") }
            }
        }
    }

    /** The bookmarks listener shows the result right away, and a problem pops up on any screen. */
    fun addBookmark(message: Message) = changeBookmark("save") { uid -> add(uid, message) }

    fun removeBookmark(messageId: String) = changeBookmark("remove") { uid -> remove(uid, messageId) }

    private fun changeBookmark(what: String, change: suspend BookmarkRepository.(String) -> Unit) {
        val uid = _state.value.uid ?: return
        viewModelScope.launch {
            runCatching { bookmarks.change(uid) }.onFailure {
                updateIfSignedIn(uid) { it.copy(notice = "Couldn't $what that bookmark. Please try again.") }
            }
        }
    }

    fun retryBookmarks() {
        val uid = _state.value.uid ?: return
        _state.update { it.copy(bookmarksError = null) }
        startBookmarks(uid)
    }

    fun bookmarkedMessage(bookmark: Bookmark): Flow<Reading<Message?>> =
        chats.observeMessage(bookmark.chatId, bookmark.messageId)

    /** Call before opening the chat, which then goes to the message. */
    fun startOpeningBookmark(bookmark: Bookmark) {
        _state.update { it.copy(openingBookmark = bookmark) }
    }

    fun finishOpeningBookmark(bookmark: Bookmark) {
        _state.update { if (it.openingBookmark == bookmark) it.copy(openingBookmark = null) else it }
    }

    /** Joins the group or declines; [onJoined] gets the chat id. */
    fun answerInvite(invite: GroupInvite, accept: Boolean, onJoined: (String) -> Unit) {
        if (_state.value.answeringInvite != null) return
        _state.update { it.copy(answeringInvite = invite.chatId, inviteError = null) }
        viewModelScope.launch {
            val result = runCatching { chats.answerInvite(invite.chatId, accept) }
            val problem = result.exceptionOrNull()?.let {
                ServerErrors.text(it, "Couldn't answer the invite. Try again.")
            }
            _state.update { it.copy(answeringInvite = null, inviteError = problem) }
            if (accept && result.isSuccess) onJoined(invite.chatId)
        }
    }

    /** The blocks listener shows the result, and a problem pops up on any screen. */
    fun setBlocked(uid: String, blocked: Boolean) {
        val me = _state.value.uid ?: return
        if (_state.value.changingBlockUid != null) return
        _state.update { it.copy(changingBlockUid = uid) }
        viewModelScope.launch {
            val problem = runCatching { moderation.setBlocked(uid, blocked) }.exceptionOrNull()
                ?.let { ServerErrors.text(it, "Something went wrong. Try again.") }
            updateIfSignedIn(me) { it.copy(changingBlockUid = null, notice = problem ?: it.notice) }
        }
    }

    /** Keeps these people's names, colors and photos current until sign out. */
    fun followProfiles(uids: Set<String>) {
        if (_state.value.isSignedIn) publicProfileListeners.follow(uids)
    }

    /** Pull to refresh and Try Again: listens to the chats anew. */
    fun refreshChats() {
        val uid = _state.value.uid ?: return
        if (_state.value.profile == null || refreshJob?.isActive == true) return
        _state.update { it.copy(isRefreshing = true, inviteError = null) }
        refreshJob = viewModelScope.launch {
            // Refreshing can be instant; the spinner stays long enough to be seen.
            val minimum = launch { delay(MIN_SPINNER_MS) }
            startChats(uid)
            withTimeoutOrNull(REFRESH_TIMEOUT_MS) { chatsSettled.await() }
            minimum.join()
            _state.update { it.copy(isRefreshing = false) }
        }
    }

    /** Takes a group the user just left off the list without waiting for the list's listener. */
    fun removeLeftChat(chatId: String) {
        _state.update { it.copy(chats = it.chats.filterNot { chat -> chat.id == chatId }) }
    }

    fun retryProfile() {
        val uid = _state.value.uid ?: return
        // Shows "Loading…" again, so the button visibly does something.
        _state.update { it.copy(profileError = null) }
        startProfile(uid)
    }

    /** The app came to the foreground: don't wait for the next retry. */
    fun onForeground() {
        val session = _state.value
        val uid = session.uid ?: return
        signOutIfAccountGone(uid)
        ChatKeys.shared.refresh()
        if (session.profileError != null) startProfile(uid)
        if (session.chatsError != null && session.profile != null) startChats(uid)
    }

    /**
     * An account deleted on another phone stays signed in here, showing this phone's copy of the
     * chats, because the server no longer answers it.
     */
    private fun signOutIfAccountGone(uid: String) {
        val user = auth.currentUser ?: return
        viewModelScope.launch {
            val error = runCatching { user.reload().await() }.exceptionOrNull() ?: return@launch
            if (ServerErrors.isAccountGone(error) && auth.currentUser?.uid == uid) auth.signOut()
        }
    }

    fun clearError() {
        _state.update { it.copy(error = null) }
    }

    override fun onCleared() {
        auth.removeAuthStateListener(authListener)
        super.onCleared()
    }

    private fun onAuthChanged(uid: String?, phone: String?) {
        profileJob?.cancel()
        chatsJob?.cancel()
        invitesJob?.cancel()
        refreshJob?.cancel()
        blocksJob?.cancel()
        bookmarksJob?.cancel()
        pinsJob?.cancel()
        publicProfileListeners.stop()
        MediaOutbox.shared.keepOnly(uid)
        MessageDrafts.shared.keepOnly(uid)
        GemMoves.shared.keepOnly(uid)
        HuntWords.shared.keepOnly(uid)
        SprintMoves.shared.keepOnly(uid)
        SudokuBoards.shared.keepOnly(uid)
        _state.value = SessionState(uid = uid, phoneNumber = phone, profileLoaded = uid == null)
        if (uid.isNullOrBlank()) {
            ChatKeys.shared.forget()
            return
        }

        ChatKeys.shared.refresh()
        startProfile(uid)
        startBlocks(uid)
        startBookmarks(uid)
        startPins(uid)
    }

    private fun startPins(uid: String) {
        pinsJob = viewModelScope.launch {
            pinnedChats.observe(uid).keepListening().collect { pins -> _state.update { it.copy(pins = pins) } }
        }
    }

    private fun startBookmarks(uid: String) {
        bookmarksJob?.cancel()
        bookmarksJob = viewModelScope.launch {
            bookmarks.observe(uid)
                .keepListening { problem -> _state.update { it.copy(bookmarksError = problem) } }
                .collect { list -> _state.update { it.copy(bookmarks = list) } }
        }
    }

    private fun startBlocks(uid: String) {
        blocksJob = viewModelScope.launch {
            moderation.observeBlockedUids(uid).keepListening().collect { uids ->
                _state.update { it.copy(blockedUids = uids.orEmpty()) }
                // Names for Settings > Blocked People, also without a shared chat.
                followProfiles(uids.orEmpty().toSet())
            }
        }
    }

    private fun startProfile(uid: String) {
        profileJob?.cancel()
        profileJob = viewModelScope.launch {
            users.observeProfile(uid)
                .keepListening { problem -> _state.update { it.copy(profileError = problem) } }
                .collectLatest { profile ->
                    if (profile == null) {
                        explainMissingProfile(uid)
                    } else {
                        _state.update { it.copy(profile = profile, profileLoaded = true) }
                        if (chatsJob?.isActive != true) startChats(uid)
                    }
                }
        }
    }

    /** Profile setup opens only once the server has said that the account wasn't deleted. */
    private suspend fun explainMissingProfile(uid: String) {
        _state.update { it.withMissingProfile() }
        val deleted = keepAsking({ problem -> _state.update { it.copy(profileError = problem) } }) {
            users.isAccountDeleted(uid)
        }
        _state.update { it.withMissingProfileExplained(deleted) }
    }

    /** Listens to the chats and invites, in place of any earlier listeners. */
    private fun startChats(uid: String) {
        invitesJob?.cancel()
        invitesJob = viewModelScope.launch {
            chats.observeMyInvites(uid).keepListening()
                .collect { list -> _state.update { it.copy(invites = list) } }
        }
        chatsJob?.cancel()
        chatsSettled.complete(Unit)
        val settled = CompletableDeferred<Unit>()
        chatsSettled = settled
        chatsJob = viewModelScope.launch {
            chats.observeChats(uid)
                .keepListening { problem ->
                    _state.update { it.copy(chatsError = problem) }
                    if (problem != null) settled.complete(Unit)
                }
                .collect { list ->
                    _state.update { it.copy(chats = list, chatsLoaded = true) }
                    settled.complete(Unit)
                    followProfiles(list.flatMap { it.memberIds }.toSet())
                }
        }
    }

    companion object {
        private const val MIN_SPINNER_MS = 500L
        private const val REFRESH_TIMEOUT_MS = 15_000L
        private const val SIGN_OUT_TIMEOUT_MS = 5_000L

        val Factory = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T = AppViewModel() as T
        }
    }
}
