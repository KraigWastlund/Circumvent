package com.ktw.circumvent.util

import com.ktw.circumvent.model.Message
import java.time.Instant
import java.time.ZoneId

object ThreadGrouping {
    /** A new sender run starts after this much silence even from the same person. */
    const val MAX_GAP_MS = 5 * 60 * 1000L

    /**
     * Ids of messages that start a run (and so show the sender in Left Aligned): a different
     * sender, a gap over [MAX_GAP_MS], or a new calendar day.
     */
    fun runStartIds(messages: List<Message>, zone: ZoneId = ZoneId.systemDefault()): Set<String> {
        fun day(message: Message) = Instant.ofEpochMilli(message.createdAtEpochMs).atZone(zone).toLocalDate()
        return messages.filterIndexed { index, message ->
            val previous = messages.getOrNull(index - 1)
            previous == null || previous.senderId != message.senderId ||
                message.createdAtEpochMs - previous.createdAtEpochMs > MAX_GAP_MS || day(previous) != day(message)
        }.mapTo(HashSet()) { it.id }
    }

    /**
     * Ids of messages from a different person than the message right before them. Unlike a run
     * start, a time gap doesn't count.
     */
    fun senderChangeIds(messages: List<Message>): Set<String> =
        messages.zipWithNext()
            .filter { (previous, message) -> !message.type.isSystem && changesSender(previous, message.senderId) }
            .mapTo(HashSet()) { (_, message) -> message.id }

    /** False at the top of the thread and after a system line, which has its own space. */
    fun changesSender(previous: Message?, senderId: String): Boolean =
        previous != null && !previous.type.isSystem && previous.senderId != senderId
}
