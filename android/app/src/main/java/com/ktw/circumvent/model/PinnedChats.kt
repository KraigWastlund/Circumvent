package com.ktw.circumvent.model

/**
 * The favorite chats in the grid above the chat list, and how many go side by side. In
 * `users/{uid}/settings/chatList`, so iPhone and Android show the same.
 *
 * [chatIds] can have chats that aren't in the list right now, such as a deleted one that comes back
 * with its next message.
 */
data class PinnedChats(val chatIds: List<String> = emptyList(), val columns: Int = DEFAULT_COLUMNS) {
    /** Puts the chats in [shownOrder], the ones in the grid, in that order. The others keep their places. */
    fun reordered(shownOrder: List<String>): PinnedChats {
        val shown = shownOrder.filter { it in chatIds }
        val next = shown.iterator()
        return copy(chatIds = chatIds.map { if (it in shown) next.next() else it })
    }

    companion object {
        const val DEFAULT_COLUMNS = 4
        val COLUMN_CHOICES = listOf(3, 4, 5)
    }
}

/** With the element at [from] moved to [to]. */
fun <T> List<T>.moved(from: Int, to: Int): List<T> = toMutableList().apply { add(to, removeAt(from)) }
