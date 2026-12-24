package com.ktw.circumvent.model

/** A list everyone in a chat shares, such as groceries (`chats/{chatId}/lists/{listId}`). */
data class SharedList(val id: String, val title: String, val createdAtEpochMs: Long) {
    companion object {
        /** The Firestore rules allow no more than this. */
        const val MAX_TITLE_LENGTH = 80

        fun newestFirst(lists: List<SharedList>): List<SharedList> =
            lists.sortedWith(compareByDescending<SharedList> { it.createdAtEpochMs }.thenByDescending { it.id })

        /**
         * Text as it is saved: trimmed and cut to [limit], or null when nothing is left. Counts
         * UTF-16 units, which is never fewer than the rules count.
         */
        fun entry(raw: String, limit: Int): String? {
            var text = raw.trim().take(limit)
            // Not half an emoji.
            if (text.lastOrNull()?.isHighSurrogate() == true) text = text.dropLast(1)
            return text.trim().ifEmpty { null }
        }
    }
}

/** What it takes to open a shared list, also from the thread line about it. */
data class SharedListLink(val id: String, val title: String)

/** One line of a shared list (`chats/{chatId}/lists/{listId}/items/{itemId}`). */
data class SharedListItem(
    val id: String,
    val text: String,
    val createdAtEpochMs: Long,
    val isDone: Boolean = false,
    /** Who checked it off, and when. Null while it isn't checked. */
    val doneBy: String? = null,
    val doneAtEpochMs: Long? = null,
) {
    private val sortTime: Long get() = if (isDone) doneAtEpochMs ?: createdAtEpochMs else createdAtEpochMs

    companion object {
        /** The Firestore rules allow no more than this. */
        const val MAX_TEXT_LENGTH = 500

        /**
         * What is left to do, newest first so an added item shows up right under the text field,
         * then what is checked off, latest first.
         */
        fun displayOrder(items: List<SharedListItem>): List<SharedListItem> = items.sortedWith(
            compareBy<SharedListItem> { it.isDone }.thenByDescending { it.sortTime }.thenByDescending { it.id },
        )
    }
}
