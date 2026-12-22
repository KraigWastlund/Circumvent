package com.ktw.circumvent.util

object NotificationRouting {
    const val EXTRA_CHAT_ID = "chatId"

    fun chatIdFrom(extras: Map<String, String?>): String? =
        extras[EXTRA_CHAT_ID]?.trim()?.takeIf { it.isNotEmpty() }

    fun chatIdFromIntentExtras(chatId: String?, dataChatId: String? = null): String? =
        chatIdFrom(mapOf(EXTRA_CHAT_ID to (chatId ?: dataChatId)))

    fun shouldSuppressForegroundBanner(viewingChatId: String?, payloadChatId: String?): Boolean {
        if (viewingChatId.isNullOrBlank() || payloadChatId.isNullOrBlank()) return false
        return viewingChatId == payloadChatId
    }
}
