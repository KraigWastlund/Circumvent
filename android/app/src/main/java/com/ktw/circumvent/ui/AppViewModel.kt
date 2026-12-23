package com.ktw.circumvent.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestoreException
import com.ktw.circumvent.data.ChatRepository
import com.ktw.circumvent.data.UserRepository
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.UserProfile
import com.ktw.circumvent.util.ChatIdentity
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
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
    val error: String? = null,
    val pendingChatId: String? = null,
) {
    val isSignedIn: Boolean get() = !uid.isNullOrBlank()
    val needsProfileSetup: Boolean get() = isSignedIn && profileLoaded && profile == null

    val chatListStatus: ChatListStatus
        get() = when {
            chats.isNotEmpty() || invites.isNotEmpty() -> ChatListStatus.LIST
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
) : ViewModel() {
    private val _state = MutableStateFlow(
        SessionState(uid = auth.currentUser?.uid, phoneNumber = auth.currentUser?.phoneNumber),
    )
    val state: StateFlow<SessionState> = _state.asStateFlow()

    private var profileJob: Job? = null
    private var chatsJob: Job? = null
    private var invitesJob: Job? = null
    private var refreshJob: Job? = null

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

    fun saveProfile(displayName: String, avatarColor: String) {
        val uid = _state.value.uid ?: return
        val phone = _state.value.phoneNumber
        if (phone.isNullOrBlank()) {
            _state.update { it.copy(error = "Your account is missing a verified phone number.") }
            return
        }
        viewModelScope.launch {
            runCatching {
                users.saveProfile(uid, phone, displayName, avatarColor, _state.value.profile)
            }.onFailure { error ->
                _state.update { it.copy(error = error.message) }
            }
        }
    }

    fun signOut(context: android.content.Context) {
        viewModelScope.launch {
            com.ktw.circumvent.push.PushNotifications.removeTokenForSignOut(context)
            auth.signOut()
        }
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

    /** Joins the group or declines; [onJoined] gets the chat id. */
    fun answerInvite(invite: GroupInvite, accept: Boolean, onJoined: (String) -> Unit) {
        if (_state.value.answeringInvite != null) return
        _state.update { it.copy(answeringInvite = invite.chatId, inviteError = null) }
        viewModelScope.launch {
            val result = runCatching { chats.answerInvite(invite.chatId, accept) }
            _state.update { it.copy(answeringInvite = null, inviteError = result.exceptionOrNull()?.message) }
            if (accept && result.isSuccess) onJoined(invite.chatId)
        }
    }

    /** Pull to refresh and Try Again: listens to the chats anew. */
    fun refreshChats() {
        val uid = _state.value.uid ?: return
        if (_state.value.profile == null || refreshJob?.isActive == true) return
        _state.update { it.copy(isRefreshing = true) }
        refreshJob = viewModelScope.launch {
            // Refreshing can be instant; the spinner stays long enough to be seen.
            val minimum = launch { delay(MIN_SPINNER_MS) }
            startChats(uid)
            withTimeoutOrNull(REFRESH_TIMEOUT_MS) { chatsSettled.await() }
            minimum.join()
            _state.update { it.copy(isRefreshing = false) }
        }
    }

    fun retryProfile() {
        val uid = _state.value.uid ?: return
        // Shows "Loading…" again, so the button visibly does something.
        _state.update { it.copy(profileError = null) }
        startProfile(uid)
    }

    /** The app came to the foreground: don't wait for the next retry. */
    fun retryIfFailed() {
        val session = _state.value
        val uid = session.uid ?: return
        if (session.profileError != null) startProfile(uid)
        if (session.chatsError != null && session.profile != null) startChats(uid)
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
        _state.value = SessionState(uid = uid, phoneNumber = phone, profileLoaded = uid == null)
        if (uid.isNullOrBlank()) return

        startProfile(uid)
    }

    private fun startProfile(uid: String) {
        profileJob?.cancel()
        profileJob = viewModelScope.launch {
            users.observeProfile(uid)
                .keepListening { problem -> _state.update { it.copy(profileError = problem) } }
                .collect { profile ->
                    _state.update { it.copy(profile = profile, profileLoaded = true) }
                    if (profile != null && chatsJob?.isActive != true) startChats(uid)
                }
        }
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
                    // On its own, so a slow or offline lookup doesn't hold up the chat list.
                    launch { prefetch(list.flatMap { it.memberIds }.toSet()) }
                }
        }
    }

    private suspend fun prefetch(uids: Set<String>) {
        val missing = uids.filter { _state.value.publicProfiles[it] == null }
        val loaded = missing.mapNotNull { id ->
            try {
                users.fetchPublicProfile(id)?.let { id to it }
            } catch (_: FirebaseFirestoreException) {
                null // Offline and never loaded before; tried again when the list changes.
            }
        }.toMap()
        if (loaded.isNotEmpty()) {
            _state.update { it.copy(publicProfiles = it.publicProfiles + loaded) }
        }
    }

    companion object {
        private const val MIN_SPINNER_MS = 500L
        private const val REFRESH_TIMEOUT_MS = 15_000L

        val Factory = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T = AppViewModel() as T
        }
    }
}
