package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat

/** Who a chat list row shows. The same rules as ChatListRowLogic on iPhone. */
object ChatListRowLogic {
    const val MAX_CLUSTER_CIRCLES = 4
    private const val DELETED_MESSAGE = "Message deleted"
    private const val DELETED_ACCOUNT = "Deleted account"

    /**
     * [memberIds] get their own circle, in a stable order. [overflow] members are left out and
     * shown as a "+N" circle; 0 when everyone fits.
     */
    data class Cluster(val memberIds: List<String>, val overflow: Int)

    /**
     * The other members, creator first and then in member order, so a group's cluster doesn't
     * rearrange as messages come in. Someone alone in a group sees themselves.
     */
    fun cluster(chat: Chat, currentUid: String): Cluster {
        val people = people(chat, currentUid)
        if (people.size <= MAX_CLUSTER_CIRCLES) return Cluster(people, 0)
        val shown = MAX_CLUSTER_CIRCLES - 1
        return Cluster(people.take(shown), people.size - shown)
    }

    /**
     * Name in front of a group's last message: "You", a first name, or the full name when two
     * members share a first name. Null when there's nothing to attribute: one-to-one chats, no
     * messages, an unknown sender, or a deleted message (that preview already names the person).
     */
    fun senderLabel(chat: Chat, currentUid: String, nameOf: (String) -> String?): String? {
        val senderId = chat.lastMessageSenderId
        val text = chat.lastMessageText
        if (!chat.isGroup || senderId.isNullOrEmpty() || text.isNullOrBlank()) return null
        if (text == DELETED_MESSAGE || text.startsWith("$DELETED_MESSAGE by ")) return null
        if (senderId == currentUid) return "You"
        val name = known(nameOf(senderId)) ?: return null
        if (name == DELETED_ACCOUNT) return name
        val first = firstName(name)
        val isShared = chat.memberIds.any { uid ->
            uid != senderId && uid != currentUid &&
                known(nameOf(uid))?.let(::firstName).equals(first, ignoreCase = true)
        }
        return if (isShared) name else first
    }

    /** What TalkBack reads for the cluster, e.g. "Group with Brenda, Logan, Kim & 2 others". */
    fun clusterDescription(chat: Chat, currentUid: String, nameOf: (String) -> String?): String {
        val names = people(chat, currentUid).map { known(nameOf(it)) }
        val known = names.filterNotNull()
        if (known.isEmpty()) return "Group chat"
        // Not "& 1 other" when that person's name is known.
        val shown = known.take(if (names.size == 4) 4 else 3)
        val others = names.size - shown.size
        return "Group with " + when {
            others > 0 -> shown.joinToString(", ") + " & $others " + if (others == 1) "other" else "others"
            shown.size < 3 -> shown.joinToString(", ")
            else -> shown.dropLast(1).joinToString(", ") + " & " + shown.last()
        }
    }

    private fun people(chat: Chat, currentUid: String): List<String> {
        val ordered = (chat.memberIds.filter { it == chat.createdBy } + chat.memberIds).distinct()
        return ordered.filter { it != currentUid }.ifEmpty { ordered }
    }

    private fun known(name: String?): String? = name?.trim()?.takeIf(String::isNotEmpty)

    private fun firstName(name: String): String = name.split(Regex("\\s+")).first()
}
