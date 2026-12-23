package com.ktw.circumvent.util

import com.ktw.circumvent.model.Message

/**
 * Where the user left off in a chat, for the "Unread" line and the button that jumps there. Same
 * rules as `UnreadJump.swift` in the iPhone app.
 *
 * Opening the chat and coming back to the app both count as coming back ([cameBack]). What was
 * already read is taken at that moment, because the chat is marked read right after. Messages
 * that arrive while the chat is on screen are not something to jump back to.
 *
 * No views and no clock of its own, so it can be unit tested.
 */
data class UnreadJump(
    private val window: Window? = null,
    val spot: Spot? = null,
    /**
     * [Spot.newestUnreadId] when the user saw the spot. More missed messages can still load after
     * that and push it off screen again.
     */
    private val visitedUpTo: String? = null,
) {
    data class Window(val readAtEpochMs: Long, val cameBackAtEpochMs: Long)

    /** The place between the last read message and the first unread one. */
    data class Spot(
        /** The message right above the first unread one, or null when none is loaded. */
        val lastReadId: String?,
        val firstUnreadId: String,
        val newestUnreadId: String,
        /**
         * False while the last read message is further back than the loaded part of the chat.
         * [firstUnreadId] is then only the oldest one loaded.
         */
        val isLoaded: Boolean,
    )

    enum class Position {
        ABOVE,
        ON_SCREEN,
        BELOW,

        /** Nothing is laid out yet. */
        UNKNOWN,
    }

    /** A laid-out row, measured down from the top of the visible area. */
    data class Row(val top: Int, val bottom: Int)

    /** There is a spot the user hasn't been to yet. */
    val isWaiting: Boolean get() = spot != null && spot.newestUnreadId != visitedUpTo

    /** The message to put the line above. */
    val dividerId: String? get() = spot?.takeIf { it.isLoaded }?.firstUnreadId

    /**
     * Call when the chat comes on screen, before marking it read.
     * @param readAtEpochMs When the user last read the chat; null if never, which leaves no spot.
     */
    fun cameBack(readAtEpochMs: Long?, nowEpochMs: Long): UnreadJump {
        // Just a look at another app doesn't take away a spot they still want to go to.
        if (readAtEpochMs == null || isWaiting) return this
        return copy(window = Window(readAtEpochMs, nowEpochMs))
    }

    /**
     * Call when messages load or change. An earlier spot stays until there is a new one.
     * @param messages The loaded part of the chat, oldest first.
     */
    fun messagesChanged(messages: List<Message>, hasOlder: Boolean, currentUid: String): UnreadJump {
        if (window == null) return this
        val missed = messages.takeWhile { it.createdAtEpochMs <= window.cameBackAtEpochMs }
        // Whoever wrote something, on another device say, had read what was above it.
        val lastRead = missed.indexOfLast { it.createdAtEpochMs <= window.readAtEpochMs || it.senderId == currentUid }
        val unread = missed.drop(lastRead + 1)
        // "Kraig added Logan" doesn't make a chat unread.
        val first = unread.indexOfFirst { !it.type.isSystem }
        if (first < 0) return this
        val firstIndex = lastRead + 1 + first
        return copy(
            spot = Spot(
                lastReadId = messages.getOrNull(firstIndex - 1)?.id,
                firstUnreadId = messages[firstIndex].id,
                newestUnreadId = unread.last { !it.type.isSystem }.id,
                isLoaded = lastRead >= 0 || !hasOlder,
            ),
        )
    }

    /** Call when the spot was on screen. */
    fun visited(): UnreadJump = copy(visitedUpTo = spot?.newestUnreadId)

    /** Whether the last read message, or the start of the first unread one, is on screen. */
    fun isOnScreen(rows: Map<String, Row>, viewportHeight: Int): Boolean {
        if (spot == null || !spot.isLoaded) return false
        val lastRead = spot.lastReadId?.let(rows::get)
        if (lastRead != null && lastRead.bottom > 1 && lastRead.top < viewportHeight - 1) return true
        val top = rows[spot.firstUnreadId]?.top ?: return false
        return top >= -1 && top < viewportHeight - 1
    }

    /**
     * Where the spot is compared to the visible part of the chat.
     * @param messages All loaded messages, oldest first.
     */
    fun position(messages: List<Message>, rows: Map<String, Row>, viewportHeight: Int): Position {
        if (spot == null || viewportHeight <= 0) return Position.UNKNOWN
        if (isOnScreen(rows, viewportHeight)) return Position.ON_SCREEN
        val firstVisible = messages.indexOfFirst { message ->
            rows[message.id]?.let { it.bottom > 0 && it.top < viewportHeight } == true
        }
        if (firstVisible < 0) return Position.UNKNOWN
        if (!spot.isLoaded) return Position.ABOVE
        val index = messages.indexOfFirst { it.id == spot.firstUnreadId }
        return when {
            index < 0 -> Position.UNKNOWN
            // Equal: the first unread message is so tall that its start is off screen.
            index <= firstVisible -> Position.ABOVE
            else -> Position.BELOW
        }
    }
}
