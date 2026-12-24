package com.ktw.circumvent.data

import com.google.firebase.FirebaseApp
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.functions.FirebaseFunctions
import com.ktw.circumvent.util.MessageCipher
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Reads and writes the encrypted text of messages with the keys of the user's chats. The same as
 * ChatKeys.swift on the iPhone.
 *
 * The `getChatKeys` function gives a member the keys of their chats. They are kept on the phone,
 * so chats can be read and written offline. When a chat's key is missing, it is asked for, and
 * [changes] tells when text that couldn't be read now can be.
 */
class ChatKeys(
    private val store: ChatKeyStore,
    private val scope: CoroutineScope,
    private val currentUid: () -> String?,
    private val now: () -> Long = System::currentTimeMillis,
    private val fetch: suspend () -> Response,
) {
    class Response(val keys: Map<String, SecretKeySpec>, val encrypt: Boolean) {
        companion object {
            /** What `getChatKeys` returned. */
            fun from(data: Any?): Response {
                val fields = data as? Map<*, *>
                val keys = checkNotNull(fields?.get("keys") as? Map<*, *>) { "The server sent no chat keys." }
                return Response(
                    keys = keys.mapNotNull { (id, key) ->
                        if (id is String && key is String) MessageCipher.key(key)?.let { id to it } else null
                    }.toMap(),
                    encrypt = fields["encrypt"] == true,
                )
            }
        }
    }

    private val _changes = MutableStateFlow(0)

    /** A new number whenever the keys changed. */
    val changes: StateFlow<Int> = _changes.asStateFlow()

    private val isFetching = MutableStateFlow(false)

    private val lock = Any()
    // Everything below is only used with the lock held.
    private var saved: ChatKeyring? = null
    private var isLoaded = false
    private val missing = mutableSetOf<String>()
    private var fetchAgain = false
    private var retries = 0
    private var retryJob: Job? = null

    // region Text

    /** The readable form of stored text, or null when it can't be read (yet). */
    fun open(stored: String, chatId: String): String? {
        if (!MessageCipher.isSealed(stored)) return stored
        val key = key(chatId)
        if (key == null) {
            need(chatId)
            return null
        }
        return MessageCipher.open(stored, key)
    }

    /** Waits a moment for the chat's key if new messages need one, such as in a new chat. */
    suspend fun prepare(chatId: String) {
        val isReady = synchronized(lock) { keyring()?.let { !it.encrypts || chatId in it.keys } ?: false }
        if (isReady) return
        need(chatId)
        withTimeoutOrNull(MAX_WAIT_MS) { isFetching.first { !it } }
    }

    /**
     * What to store for [text]. Plain while encryption is off or without the key: the server
     * encrypts it when it arrives.
     */
    fun textToStore(text: String, chatId: String): String {
        val key = synchronized(lock) { keyring()?.takeIf { it.encrypts }?.keys?.get(chatId) } ?: return text
        return MessageCipher.seal(text, key)
    }

    // endregion

    // region Keys

    /** For sign-in, and when the app comes to the front: new chats, and whether to encrypt. */
    fun refresh() {
        scope.launch {
            val isDue = synchronized(lock) {
                retries = 0
                val keyring = keyring()
                // An age below zero means the phone's clock was changed.
                missing.isNotEmpty() || keyring == null || now() - keyring.fetchedAtMs !in 0..MAX_AGE_MS
            }
            if (isDue) request()
        }
    }

    /** On sign-out. */
    fun forget() {
        synchronized(lock) {
            saved = null
            isLoaded = true
            missing.clear()
            fetchAgain = false
            retries = 0
            retryJob?.cancel()
            retryJob = null
            store.save(null)
        }
    }

    private fun key(chatId: String): SecretKeySpec? = synchronized(lock) { keyring()?.keys?.get(chatId) }

    /** Asks for a chat's key if it isn't here. Asking again while it's on its way does nothing. */
    private fun need(chatId: String) {
        val isNew = synchronized(lock) { keyring()?.keys?.get(chatId) == null && missing.add(chatId) }
        if (isNew) request()
    }

    /** Only with the lock held. Never the keys of someone who was signed in before. */
    private fun keyring(): ChatKeyring? {
        if (!isLoaded) {
            saved = store.load()
            isLoaded = true
        }
        return saved?.takeIf { it.uid == currentUid() }
    }

    private fun request() {
        synchronized(lock) {
            if (isFetching.value) {
                // The answer on its way may be from before a chat was made.
                fetchAgain = true
                return
            }
            isFetching.value = true
            retryJob?.cancel()
            retryJob = null
        }
        scope.launch {
            do {
                val uid = currentUid()
                val response = if (uid == null) null else runCatching { fetch() }.getOrNull()
            } while (finish(uid, response))
        }
    }

    /** Keeps the answer; null when there was none. Returns whether to ask again right away. */
    private fun finish(uid: String?, response: Response?): Boolean = synchronized(lock) {
        val isSameUser = uid != null && uid == currentUid()
        if (uid != null && response != null && isSameUser) {
            val before = keyring()?.keys
            val new = ChatKeyring(uid, response.keys, response.encrypt, now())
            saved = new
            store.save(new)
            missing -= new.keys.keys
            if (before != new.keys) _changes.update { it + 1 }
        }
        val repeats = currentUid() != null && (!isSameUser || (fetchAgain && missing.isNotEmpty()))
        fetchAgain = false
        if (!repeats) {
            isFetching.value = false
            if (isSameUser && (response == null || missing.isNotEmpty())) scheduleRetry()
        }
        repeats
    }

    /** Only with the lock held. After the last try it waits for [refresh]. */
    private fun scheduleRetry() {
        if (retries >= MAX_RETRIES) return
        val wait = FIRST_RETRY_MS shl retries
        retries++
        retryJob = scope.launch {
            delay(wait)
            // Not as part of this job, which a new request cancels.
            scope.launch { request() }
        }
    }

    // endregion

    companion object {
        const val MAX_AGE_MS = 3_600_000L
        const val MAX_WAIT_MS = 3_000L
        const val FIRST_RETRY_MS = 2_000L
        private const val MAX_RETRIES = 8

        val shared: ChatKeys by lazy {
            ChatKeys(
                store = KeystoreChatKeyStore { FirebaseApp.getInstance().applicationContext },
                scope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
                currentUid = { FirebaseAuth.getInstance().currentUser?.uid },
                fetch = {
                    Response.from(FirebaseFunctions.getInstance().getHttpsCallable("getChatKeys").call().await().getData())
                },
            )
        }
    }
}

/**
 * Turns snapshots into what the app shows, away from the main thread because long chats have much
 * to decrypt. The last snapshot is read again when the chat keys change, so text that couldn't be
 * read shows up.
 */
fun <S, T> Flow<S>.readWith(keys: ChatKeys, read: (S) -> T): Flow<T> =
    conflate().combine(keys.changes) { snapshot, _ -> read(snapshot) }.flowOn(Dispatchers.Default)
