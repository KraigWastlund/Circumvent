package com.ktw.circumvent.model

enum class MessageType {
    TEXT,
    IMAGE,
    VIDEO,
    ;

    val wireValue: String
        get() = name.lowercase()

    companion object {
        fun fromWire(value: String): MessageType? =
            entries.firstOrNull { it.wireValue == value }
    }
}
