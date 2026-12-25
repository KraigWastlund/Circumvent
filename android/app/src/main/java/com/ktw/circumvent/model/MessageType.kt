package com.ktw.circumvent.model

enum class MessageType(val wireValue: String) {
    TEXT("text"),
    IMAGE("image"),
    VIDEO("video"),

    /** A voice message. */
    AUDIO("audio"),

    /** "Kraig added Logan". Only the server writes these. */
    MEMBER_ADDED("memberAdded"),

    /** "Brenda added Milk to Groceries", about a shared list. Only the server writes these. */
    LIST_CHANGE("listChange"),
    ;

    /** A centered line about the chat itself, not something a person sent. */
    val isSystem: Boolean
        get() = this == MEMBER_ADDED || this == LIST_CHANGE

    companion object {
        fun fromWire(value: String): MessageType? =
            entries.firstOrNull { it.wireValue == value }
    }
}
