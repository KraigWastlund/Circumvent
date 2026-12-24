package com.ktw.circumvent.util

object NotificationRouting {
    const val EXTRA_CHAT_ID = "chatId"

    /** Title when a push names neither the chat nor the sender. Same as notificationTitle in push.ts. */
    const val FALLBACK_TITLE = "Yak Yak"

    fun title(notificationTitle: String?, dataTitle: String?): String =
        listOf(notificationTitle, dataTitle)
            .firstNotNullOfOrNull { it?.trim()?.takeIf(String::isNotEmpty) }
            ?: FALLBACK_TITLE

    fun chatIdFrom(extras: Map<String, String?>): String? =
        extras[EXTRA_CHAT_ID]?.trim()?.takeIf { it.isNotEmpty() }

    fun chatIdFromIntentExtras(chatId: String?, dataChatId: String? = null): String? =
        chatIdFrom(mapOf(EXTRA_CHAT_ID to (chatId ?: dataChatId)))

    fun shouldSuppressForegroundBanner(viewingChatId: String?, payloadChatId: String?): Boolean {
        if (viewingChatId.isNullOrBlank() || payloadChatId.isNullOrBlank()) return false
        return viewingChatId == payloadChatId
    }
}
