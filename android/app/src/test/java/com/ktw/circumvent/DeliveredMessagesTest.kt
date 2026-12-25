package com.ktw.circumvent

import com.ktw.circumvent.data.DeliveredMessages
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.MessagePageSnapshot
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class DeliveredMessagesTest {
    private fun message(id: String, effect: MessageEffect? = null, isSending: Boolean = true) = Message(
        id = id,
        chatId = "c1",
        senderId = "alice",
        type = MessageType.TEXT,
        text = id,
        effect = effect,
        createdAtEpochMs = 1L,
        isSending = isSending,
    )

    private fun reading(vararg messages: Message): Reading<MessagePageSnapshot> =
        Reading.Value(MessagePageSnapshot(messages.toList(), messages.size, oldest = null, isFromCache = false), false)

    @Test
    fun sendingEndsWhenTheServerAcceptsTheMessageWithoutTheListener() = runTest(UnconfinedTestDispatcher()) {
        val delivered = DeliveredMessages()
        // The listener reports this once and then lags behind.
        val listener = MutableStateFlow(
            reading(message("old", isSending = false), message("plain"), message("effect", MessageEffect.FIREWORKS)),
        )
        val sending = mutableListOf<List<String>>()
        backgroundScope.launch {
            delivered.applyTo(listener).keepListening().collect { page ->
                sending += page.messages.filter { it.isSending }.map { it.id }
            }
        }
        delivered.add("plain")
        delivered.add("effect")
        // Nothing in this chat, so nothing new to show.
        delivered.add("elsewhere")
        assertEquals(listOf(listOf("plain", "effect"), listOf("effect"), emptyList()), sending)

        // The listener still says a delivered message is unsent, and brings a new one.
        listener.value = reading(message("plain"), message("next"))
        assertEquals(listOf("next"), sending.last())
    }
}
