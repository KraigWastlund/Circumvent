package com.ktw.circumvent.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.ktw.circumvent.data.ChatRepository
import com.ktw.circumvent.data.UserRepository
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.util.MessagePager
import com.ktw.circumvent.util.TapbackLogic
import com.ktw.circumvent.util.TypingPresence
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

data class ThreadState(
    val chat: Chat? = null,
    val invites: List<GroupInvite> = emptyList(),
    /** The loaded part of the chat, oldest first. */
    val messages: List<Message> = emptyList(),
    val hasOlderMessages: Boolean = false,
    val olderPageCount: Int = 0,
    val draft: String = "",
    val error: String? = null,
    val left: Boolean = false,
    val nowEpochMs: Long = System.currentTimeMillis(),
)

class ChatThreadViewModel(
    private val chatId: String,
    private val currentUid: String,
    private val chats: ChatRepository = ChatRepository(),
    private val users: UserRepository = UserRepository(),
) : ViewModel() {
    private val _state = MutableStateFlow(ThreadState())
    val state: StateFlow<ThreadState> = _state.asStateFlow()
    private var lastTypingPublishAt: Long? = null
    private var ticker: Job? = null
    private val pager = MessagePager(
        scope = viewModelScope,
        listen = { range, onChange -> chats.listenToMessages(chatId, range, onChange) },
        onChange = { loaded ->
            _state.update {
                it.copy(
                    messages = loaded.messages,
                    hasOlderMessages = loaded.hasOlder,
                    olderPageCount = loaded.olderPageCount,
                )
            }
        },
    )

    init {
        viewModelScope.launch {
            chats.observeChat(chatId).collect { chat -> _state.update { it.copy(chat = chat) } }
        }
        pager.start()
        viewModelScope.launch {
            chats.observeInvites(chatId).collect { invites -> _state.update { it.copy(invites = invites) } }
        }
        ticker = viewModelScope.launch {
            while (isActive) {
                delay(1_000)
                _state.update { it.copy(nowEpochMs = System.currentTimeMillis()) }
            }
        }
        markRead()
    }

    /** Loads the messages before the oldest loaded one, unless that is already happening. */
    fun loadOlderMessages() = pager.loadOlder()

    fun onDraftChanged(value: String) {
        _state.update { it.copy(draft = value) }
        val trimmed = value.trim()
        if (trimmed.isEmpty()) {
            clearTyping()
            return
        }
        val now = System.currentTimeMillis()
        if (!TypingPresence.shouldPublish(lastTypingPublishAt, now)) return
        lastTypingPublishAt = now
        viewModelScope.launch {
            runCatching { chats.setTyping(chatId, currentUid, true) }
        }
    }

    fun send() {
        val text = _state.value.draft
        _state.update { it.copy(draft = "") }
        lastTypingPublishAt = null
        viewModelScope.launch {
            runCatching { chats.sendText(chatId, currentUid, text) }
                .onFailure { error -> _state.update { it.copy(draft = text, error = error.message) } }
        }
    }

    fun toggleReaction(message: Message, tapped: Tapback) {
        val next = TapbackLogic.toggled(message.tapbacks[currentUid], tapped)
        viewModelScope.launch {
            runCatching { chats.setReaction(chatId, message.id, currentUid, next) }
                .onFailure { error -> _state.update { it.copy(error = error.message) } }
        }
    }

    fun setMuted(muted: Boolean) {
        viewModelScope.launch {
            runCatching { chats.setMuted(chatId, currentUid, muted) }
                .onFailure { error -> _state.update { it.copy(error = error.message) } }
        }
    }

    fun markRead() {
        viewModelScope.launch {
            runCatching { chats.markRead(chatId, currentUid) }
        }
    }

    fun clearTyping() {
        lastTypingPublishAt = null
        viewModelScope.launch {
            runCatching { chats.setTyping(chatId, currentUid, false) }
        }
    }

    fun rename(title: String) {
        viewModelScope.launch {
            runCatching { chats.renameGroup(chatId, title) }
                .onFailure { error -> _state.update { it.copy(error = error.message) } }
        }
    }

    fun inviteByPhone(rawPhone: String, onLookupMiss: (String) -> Unit) {
        viewModelScope.launch {
            val chat = _state.value.chat ?: return@launch
            val e164 = com.ktw.circumvent.util.PhoneNumberNormalizer.normalize(rawPhone)
            if (e164 == null) {
                _state.update { it.copy(error = "Enter a valid phone number.") }
                return@launch
            }
            val lookup = users.lookupPhone(e164)
            if (lookup == null) {
                val message = users.notRegisteredMessage(e164)
                _state.update { it.copy(error = message) }
                onLookupMiss(message)
                return@launch
            }
            runCatching { chats.invite(chat.id, lookup.uid) }
                .onFailure { error -> _state.update { it.copy(error = error.message) } }
        }
    }

    fun leave() {
        val chat = _state.value.chat ?: return
        viewModelScope.launch {
            runCatching { chats.leaveGroup(chat, currentUid) }
                .onSuccess { _state.update { it.copy(left = true) } }
                .onFailure { error -> _state.update { it.copy(error = error.message) } }
        }
    }

    override fun onCleared() {
        ticker?.cancel()
        pager.stop()
        super.onCleared()
    }

    companion object {
        fun factory(chatId: String, currentUid: String) = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T =
                ChatThreadViewModel(chatId, currentUid) as T
        }
    }
}

data class NewChatState(
    val phoneInput: String = "",
    val groupName: String = "",
    val recipients: List<PhoneLookup> = emptyList(),
    val error: String? = null,
    val isWorking: Boolean = false,
    val createdChatId: String? = null,
)

class NewChatViewModel(
    private val currentUid: String,
    private val currentPhone: String,
    private val users: UserRepository = UserRepository(),
    private val chats: ChatRepository = ChatRepository(),
) : ViewModel() {
    private val _state = MutableStateFlow(NewChatState())
    val state: StateFlow<NewChatState> = _state.asStateFlow()

    fun onPhoneChanged(value: String) {
        val formatted = if (value.startsWith("+")) value else com.ktw.circumvent.util.PhoneNumberNormalizer.formatForDisplay(value)
        _state.update { it.copy(phoneInput = formatted, error = null) }
    }

    fun onGroupNameChanged(value: String) {
        _state.update { it.copy(groupName = value) }
    }

    fun addRecipient() {
        viewModelScope.launch {
            val e164 = com.ktw.circumvent.util.PhoneNumberNormalizer.normalize(_state.value.phoneInput)
            if (e164 == null) {
                _state.update { it.copy(error = "Enter a valid phone number.") }
                return@launch
            }
            if (e164 == currentPhone) {
                _state.update { it.copy(error = "That's your own number.") }
                return@launch
            }
            _state.update { it.copy(isWorking = true, error = null) }
            val lookup = runCatching { users.lookupPhone(e164) }.getOrElse { error ->
                _state.update { it.copy(isWorking = false, error = error.message) }
                return@launch
            }
            if (lookup == null) {
                _state.update { it.copy(isWorking = false, error = users.notRegisteredMessage(e164)) }
                return@launch
            }
            _state.update {
                val next = if (it.recipients.any { recipient -> recipient.uid == lookup.uid }) it.recipients else it.recipients + lookup
                it.copy(isWorking = false, recipients = next, phoneInput = "")
            }
        }
    }

    fun removeRecipient(uid: String) {
        _state.update { it.copy(recipients = it.recipients.filterNot { recipient -> recipient.uid == uid }) }
    }

    fun create() {
        viewModelScope.launch {
            _state.update { it.copy(isWorking = true, error = null) }
            runCatching {
                chats.openOrCreateChat(currentUid, _state.value.recipients, _state.value.groupName)
            }.onSuccess { chat ->
                _state.update { it.copy(isWorking = false, createdChatId = chat.id) }
            }.onFailure { error ->
                _state.update { it.copy(isWorking = false, error = error.message) }
            }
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
