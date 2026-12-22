package com.ktw.circumvent.model

enum class Tapback {
    THUMBS_UP,
    HEART,
    LAUGH,
    ;

    val emoji: String
        get() = when (this) {
            THUMBS_UP -> "👍"
            HEART -> "❤️"
            LAUGH -> "😂"
        }

    val wireValue: String
        get() = when (this) {
            THUMBS_UP -> "thumbsUp"
            HEART -> "heart"
            LAUGH -> "laugh"
        }

    companion object {
        fun fromWire(value: String): Tapback? = when (value) {
            "thumbsUp", "👍" -> THUMBS_UP
            "heart", "❤️" -> HEART
            "laugh", "😂" -> LAUGH
            else -> entries.firstOrNull { it.wireValue == value }
        }
    }
}
