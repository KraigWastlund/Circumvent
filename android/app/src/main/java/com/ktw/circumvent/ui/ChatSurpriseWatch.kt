package com.ktw.circumvent.ui

import androidx.compose.runtime.Composable
import com.google.firebase.Timestamp
import com.ktw.circumvent.util.ChatSurprise
import com.ktw.circumvent.util.MessageCursor
import com.ktw.circumvent.util.MessagePageSnapshot
import com.ktw.circumvent.util.MessageRange
import com.ktw.circumvent.util.RelativeTimestamp
import java.time.ZoneId

/**
 * Finds the message that started the surprise (see [ChatSurprise]), however far back it is. Same
 * rules as `ChatSurpriseWatch.swift` in the iPhone app. Goes away with [ChatSurprise].
 *
 * It has a listener of its own, because the thread only loads its newest messages. Being live, it
 * also notices when that message is deleted or edited. Use from the main thread.
 *
 * @param listen Starts a listener and returns how to stop it.
 * @param onChange Gets the messages that start it, oldest first, whenever they change.
 */
class ChatSurpriseWatch(
    private val sentenceHash: ULong = ChatSurprise.SENTENCE_HASH,
    private val listen: (MessageRange, (MessagePageSnapshot) -> Unit) -> () -> Unit,
    private val onChange: (List<ChatSurprise.Start>) -> Unit,
) {
    private var starts: List<ChatSurprise.Start> = emptyList()
    private var isRunning = false
    private var listenerId = 0
    private var cancel: (() -> Unit)? = null

    /** The listener covers everything from this second on. */
    private var since = 0L

    /**
     * The server has answered this listener. Before that the local copy can miss messages, and the
     * wrong one of two could count.
     */
    private var isConfirmed = false

    fun start(nowEpochMs: Long = System.currentTimeMillis()) {
        if (isRunning) return
        isRunning = true
        startListener(ChatSurprise.seconds(nowEpochMs) - ChatSurprise.LONGEST)
    }

    /** Stops listening for good. */
    fun stop() {
        isRunning = false
        cancel?.invoke()
        cancel = null
    }

    private fun startListener(from: Long) {
        cancel?.invoke()
        cancel = null
        since = from
        isConfirmed = false
        val id = ++listenerId
        // The ID only matters between messages of the same moment.
        val first = MessageCursor("0", Timestamp(from, 0))
        val cancel = listen(MessageRange.From(first)) { snapshot ->
            if (isRunning && listenerId == id) messagesChanged(snapshot)
        }
        // The first snapshot may already have replaced this listener.
        if (isRunning && listenerId == id) this.cancel = cancel else cancel()
    }

    private fun messagesChanged(snapshot: MessagePageSnapshot) {
        if (!isConfirmed && snapshot.isFromCache) return
        isConfirmed = true
        val first = snapshot.messages.firstOrNull { ChatSurprise.isSentence(it, sentenceHash) }
        val from = first?.let { ChatSurprise.seconds(it.createdAtEpochMs) - ChatSurprise.LONGEST }
        if (from != null && from < since) {
            // It doesn't count if it was sent while the lines of an even earlier one showed.
            report(emptyList())
            startListener(from)
            return
        }
        report(ChatSurprise.starts(snapshot.messages, sentenceHash))
    }

    private fun report(found: List<ChatSurprise.Start>) {
        if (found == starts) return
        starts = found
        onChange(found)
    }
}

/**
 * The surprise lines that came after a message. Part of that message's row, so scrolling to it and
 * auto-scroll see them together.
 * @param dayStarts IDs of the lines that get a date line, among others.
 * @param nameOf The name of a member, or null when it isn't known.
 */
@Composable
internal fun ChatSurpriseLines(
    lines: List<ChatSurprise.Line>,
    dayStarts: Set<String>,
    nameOf: (String) -> String?,
    nowEpochMs: Long,
    zone: ZoneId,
    timeReveal: ThreadTimeReveal,
) {
    for (line in lines) {
        if (line.id in dayStarts) DayDivider(RelativeTimestamp.dayTitle(line.epochMs, nowEpochMs, zone))
        SentTimeRow(timeReveal, time = null, spokenTime = null) { SystemMessageRow(line.text(nameOf)) }
    }
}
