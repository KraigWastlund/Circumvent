package com.ktw.circumvent.model

enum class MessageType(val wireValue: String) {
    TEXT("text"),
    IMAGE("image"),
    VIDEO("video"),

    /** A voice message. */
    AUDIO("audio"),

    /** "Kraig added Logan". Only the server writes these. */
    MEMBER_ADDED("memberAdded"),
    ;

    /** A centered line about the chat itself, not something a person sent. */
    val isSystem: Boolean
        get() = this == MEMBER_ADDED

    companion object {
        fun fromWire(value: String): MessageType? =
            entries.firstOrNull { it.wireValue == value }
    }
}
