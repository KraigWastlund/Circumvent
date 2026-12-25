package com.ktw.circumvent.data

import com.ktw.circumvent.util.MessagePageSnapshot
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update

/**
 * The messages sent since the app started that the server has accepted. Firestore keeps reporting
 * such a message as unsent until its listener has caught up as well, which can take long on a bad
 * connection, so without this it would go on showing "Sending…".
 */
class DeliveredMessages {
    private val ids = MutableStateFlow<Set<String>>(emptySet())

    fun add(id: String) = ids.update { it + id }

    /** [pages], again whenever the server accepts another message. */
    fun applyTo(pages: Flow<Reading<MessagePageSnapshot>>): Flow<Reading<MessagePageSnapshot>> =
        pages.combine(ids) { reading, ids ->
            if (reading is Reading.Value) reading.copy(value = reading.value.withDelivered(ids)) else reading
        }

    companion object {
        /** For the whole app: photos are sent outside the chat screen. */
        val shared = DeliveredMessages()
    }
}

private fun MessagePageSnapshot.withDelivered(ids: Set<String>): MessagePageSnapshot =
    if (messages.none { it.isSending && it.id in ids }) {
        this
    } else {
        copy(messages = messages.map { if (it.isSending && it.id in ids) it.copy(isSending = false) else it })
    }
