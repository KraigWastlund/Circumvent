package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.PublicProfile

object ChatIdentity {
    fun dmKey(first: String, second: String): String {
        val ordered = listOf(first, second).sorted()
        return "${ordered[0]}_${ordered[1]}"
    }

    fun sortedMemberIds(ids: List<String>): List<String> = ids.toSet().sorted()

    fun isDirectChat(memberIds: List<String>, title: String?): Boolean {
        val named = !title?.trim().isNullOrEmpty()
        return memberIds.toSet().size == 2 && !named
    }

    fun otherMemberId(chat: Chat, currentUid: String): String? =
        chat.memberIds.firstOrNull { it != currentUid }

    /** Everyone a chat shows: its members, and people who left but wrote or reacted to [messages]. */
    fun people(chat: Chat?, messages: List<Message>): Set<String> =
        chat?.memberIds.orEmpty().toSet() + messages.flatMap { it.tapbacks.keys + it.senderId }

    fun displayTitle(
        chat: Chat,
        currentUid: String,
        profiles: Map<String, PublicProfile>,
    ): String {
        val named = chat.title?.trim().orEmpty()
        if (named.isNotEmpty()) return named
        if (!chat.isGroup) {
            val otherId = otherMemberId(chat, currentUid)
            if (otherId != null) {
                val name = profiles[otherId]?.displayName?.trim().orEmpty()
                if (name.isNotEmpty()) return name
            }
        }
        val names = chat.memberIds
            .filter { it != currentUid }
            .mapNotNull { profiles[it]?.displayName?.trim()?.takeIf(String::isNotEmpty) }
        if (names.isNotEmpty()) return names.joinToString(", ")
        return chat.displayTitle
    }

    /** Name for a new group when none was entered, e.g. "Brenda, Logan". */
    fun defaultGroupTitle(names: List<String>): String =
        names.map { it.trim() }.filter { it.isNotEmpty() }.joinToString(", ").ifEmpty { "Group chat" }

    fun sortedChats(chats: List<Chat>): List<Chat> =
        chats.sortedWith(compareByDescending<Chat> { it.updatedAtEpochMs }.thenBy { it.id })
}
