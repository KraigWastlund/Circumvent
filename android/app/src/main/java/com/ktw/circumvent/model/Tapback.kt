package com.ktw.circumvent.model

/**
 * A reaction: any single emoji. [wireValue] is what is stored in Firestore. The first three
 * reactions are stored by name, which builds before the other emoji know; the rest are stored
 * as the emoji itself, which those builds skip.
 */
@ConsistentCopyVisibility
data class Tapback private constructor(val wireValue: String) {
    val emoji: String
        get() = when (this) {
            THUMBS_UP -> "👍"
            HEART -> "❤️"
            LAUGH -> "😂"
            else -> wireValue
        }

    companion object {
        val THUMBS_UP = Tapback("thumbsUp")
        val HEART = Tapback("heart")
        val LAUGH = Tapback("laugh")
        val THUMBS_DOWN = Tapback("👎")
        val SURPRISED = Tapback("😮")
        val SAD = Tapback("😢")
        val THANKS = Tapback("🙏")
        val PARTY = Tapback("🎉")
        val CLAP = Tapback("👏")

        /** Offered in the long-press menu until the person's most used ones replace them. */
        val quickPicks = listOf(THUMBS_UP, HEART, LAUGH, THUMBS_DOWN, SURPRISED, SAD, THANKS, PARTY, CLAP)

        /** Keep the same as isValidTapbackValue in firestore.rules, or the server refuses it. */
        private val SINGLE_EMOJI = Regex(
            """[0-9#*]\x{FE0F}?\x{20E3}|[\x{1F1E6}-\x{1F1FF}]{2}|[\x{A9}\x{AE}\x{203C}-\x{2BFF}\x{3030}\x{303D}\x{3297}\x{3299}\x{1F000}-\x{1F1E5}\x{1F200}-\x{1FAFF}][\x{FE0F}\x{1F3FB}-\x{1F3FF}]{0,2}[\x{E0020}-\x{E007F}]*(\x{200D}[\x{A9}\x{AE}\x{203C}-\x{2BFF}\x{3030}\x{303D}\x{3297}\x{3299}\x{1F000}-\x{1F1E5}\x{1F200}-\x{1FAFF}][\x{FE0F}\x{1F3FB}-\x{1F3FF}]{0,2}[\x{E0020}-\x{E007F}]*)*""",
        )

        /** Null unless [value] is a stored name or exactly one emoji. */
        fun fromWire(value: String): Tapback? = when (value) {
            "thumbsUp", "👍" -> THUMBS_UP
            "heart", "❤️", "❤" -> HEART
            "laugh", "😂" -> LAUGH
            else -> if (value.length <= 32 && SINGLE_EMOJI.matches(value)) Tapback(value) else null
        }
    }
}
