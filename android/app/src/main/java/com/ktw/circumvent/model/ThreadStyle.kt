package com.ktw.circumvent.model

/**
 * How a chat's thread looks. Any member picks it in Chat info / Group info; it is stored on the
 * chat document (`threadStyle`), so every member sees the same style. Same as ThreadStyle.swift
 * on the iPhone.
 *
 * @property wireValue Must match the iPhone app and `isValidThreadStyle` in firebase/firestore.rules.
 * @property rowSpacing Space in dp between rows.
 * @property senderChangeSpacing Extra space in dp above a message from someone other than the
 *   sender of the message before it.
 */
enum class ThreadStyle(
    val wireValue: String,
    val title: String,
    val summary: String,
    val rowSpacing: Int,
    val senderChangeSpacing: Int = 8,
) {
    BUBBLES("bubbles", "Bubbles", "Yours on the right, others on the left.", rowSpacing = 8),
    LEFT_ALIGNED("leftAligned", "Left Aligned", "Everyone on the left, grouped by sender.", rowSpacing = 2),
    COMPACT("compact", "Compact", "One tight line per message.", rowSpacing = 4, senderChangeSpacing = 6),
    NOTES("notes", "Notes", "Each message on its own card.", rowSpacing = 10),

    /** The spacing leaves room for the strip of tape that sticks out above each note. */
    STICKY_NOTE("stickyNote", "Sticky Note", "Paper notes stuck all over the board.", rowSpacing = 14),
    ;

    companion object {
        val DEFAULT = BUBBLES

        /** Null for a style this version doesn't know. */
        fun fromWire(value: String?): ThreadStyle? = entries.firstOrNull { it.wireValue == value }
    }
}
