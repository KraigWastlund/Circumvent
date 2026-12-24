package com.ktw.circumvent.util

import java.util.UUID

/** Where a chat's shared background photo is in Firebase Storage. Every photo gets a new name. */
object ChatBackgroundPaths {
    private val fileName = Regex("[A-Za-z0-9_-]{1,128}[.]jpg")

    fun newPath(chatId: String): String = "${folder(chatId)}${UUID.randomUUID()}.jpg"

    /** [value] if it is a photo in this chat's own background folder, as the rules require. */
    fun validated(value: Any?, chatId: String): String? =
        (value as? String)?.takeIf { it.startsWith(folder(chatId)) && fileName.matches(it.removePrefix(folder(chatId))) }

    private fun folder(chatId: String) = "chats/$chatId/background/"
}
