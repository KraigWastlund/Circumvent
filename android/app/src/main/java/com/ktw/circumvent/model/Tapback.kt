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
        fun fromWire(value: String): Tapback? =
            entries.firstOrNull { it.wireValue == value }
    }
}
