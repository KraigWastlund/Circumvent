package com.ktw.circumvent.model

/**
 * An open invite to a group. The person isn't a member, and can't read the group, until they
 * accept. Written only by the server.
 */
data class GroupInvite(
    val chatId: String,
    /** The invited person. */
    val uid: String,
    val inviterName: String? = null,
    /** The group's name when the invite was made. */
    val title: String? = null,
    val createdAtEpochMs: Long = 0L,
) {
    /** "Kraig invited you to “Family”". */
    val message: String
        get() = "${inviterName ?: "Someone"} invited you to ${title?.let { "“$it”" } ?: "a group"}"
}

/** Those who haven't joined [chat]. Someone who just joined can be in both lists for a moment. */
fun List<GroupInvite>.notYetIn(chat: Chat): List<GroupInvite> = filterNot { chat.isMember(it.uid) }
