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
        chat?.memberIds.orEmpty().toSet() +
            messages.filterNot { it.type.isSystem }.flatMap { it.tapbacks.keys + it.senderId }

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
                val name = profiles[otherId]?.shownIn(chat)?.displayName?.trim().orEmpty()
                if (name.isNotEmpty()) return name
            }
        }
        // Untitled group (e.g. created before default titles were saved).
        val names = chat.memberIds.filter { it != currentUid }.map { profiles[it]?.shownIn(chat)?.displayName }
        if (names.any { !it.isNullOrBlank() }) return defaultGroupTitle(names)
        return chat.displayTitle
    }

    /** Maximum chat title length enforced by Firestore rules. */
    const val MAX_TITLE_LENGTH = 80

    /** Title used when nobody's name is known. */
    const val GENERIC_GROUP_TITLE = "Group chat"

    /**
     * Default group title from member names, in the same format as the iPhone app: "Kraig, Brenda",
     * "Kraig, Brenda & Logan", or "Kraig, Brenda, Logan & 3 others". Missing or blank names are
     * counted in "& N others". Never empty and never longer than [MAX_TITLE_LENGTH].
     */
    fun defaultGroupTitle(memberNames: List<String?>): String {
        val known = memberNames.mapNotNull { name -> name?.trim()?.takeIf(String::isNotEmpty) }
        val total = memberNames.size
        if (known.isEmpty()) return GENERIC_GROUP_TITLE

        var shown = minOf(known.size, 3)
        // Avoid "& 1 other" when that one person's name is known; just show it.
        if (total - shown == 1 && known.size > shown) shown += 1
        while (shown >= 1) {
            val title = joinNames(known.take(shown), total - shown)
            if (title.length <= MAX_TITLE_LENGTH) return title
            shown -= 1
        }

        // Even one name plus the "others" suffix is too long: shorten the name.
        val suffix = if (total > 1) " & ${othersText(total - 1)}" else ""
        return capped(known[0], MAX_TITLE_LENGTH - suffix.length - 1) + "…" + suffix
    }

    private fun joinNames(names: List<String>, others: Int): String = when {
        others > 0 -> names.joinToString(", ") + " & " + othersText(others)
        names.size <= 2 -> names.joinToString(", ")
        else -> names.dropLast(1).joinToString(", ") + " & " + names.last()
    }

    private fun othersText(count: Int): String = if (count == 1) "1 other" else "$count others"

    /** The first [max] characters, without cutting an emoji's surrogate pair in half. */
    private fun capped(text: String, max: Int): String {
        val cut = text.take(max)
        return if (cut.length < text.length && cut.last().isHighSurrogate()) cut.dropLast(1) else cut
    }

    /** The title to save for a group: the entered name, or the default one when it is blank. */
    fun resolvedGroupTitle(entered: String?, memberNames: List<String?>): String {
        val trimmed = entered?.trim().orEmpty()
        return if (trimmed.isEmpty()) defaultGroupTitle(memberNames) else capped(trimmed, MAX_TITLE_LENGTH)
    }

    /** Member names for a default title: the creator first, then everyone else in member order. */
    fun memberNamesForDefaultTitle(chat: Chat, profiles: Map<String, PublicProfile>): List<String?> {
        val (creator, others) = chat.memberIds.partition { it == chat.createdBy }
        return (creator + others).map { profiles[it]?.shownIn(chat)?.displayName }
    }

    fun sortedChats(chats: List<Chat>): List<Chat> =
        chats.sortedWith(compareByDescending<Chat> { it.updatedAtEpochMs }.thenBy { it.id })
}
