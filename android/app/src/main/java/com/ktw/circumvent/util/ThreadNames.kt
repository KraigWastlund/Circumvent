package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.PublicProfile

/**
 * What someone is called in a chat: the Display Name they set for that chat, else the optional one
 * on their profile, else their name. The same order as on the iPhone.
 */
object ThreadNames {
    const val MAX_LENGTH = 40

    const val TOO_LONG = "Use at most $MAX_LENGTH characters."

    /** Where the name comes from. */
    enum class Source { CHAT, PROFILE, NAME }

    data class Resolved(val name: String, val source: Source)

    /** [chat] is null outside a chat, or while it loads. */
    fun resolve(chat: Chat?, profile: PublicProfile): Resolved {
        // The chat keeps the name of someone who deleted their account; it must not show anymore.
        if (profile.displayName == AccountDeletion.DELETED_NAME) return Resolved(profile.displayName, Source.NAME)
        known(chat?.memberDisplayNames?.get(profile.uid))?.let { return Resolved(it, Source.CHAT) }
        return withoutChat(profile)
    }

    /** What clearing the Display Name for a chat goes back to. */
    fun withoutChat(profile: PublicProfile): Resolved =
        known(profile.chatDisplayName)?.let { Resolved(it, Source.PROFILE) }
            ?: Resolved(profile.displayName, Source.NAME)

    /** Blank is valid: it removes the Display Name. */
    fun isValid(entered: String): Boolean = entered.trim().length <= MAX_LENGTH

    /** Trimmed; null when there is nothing to show. */
    fun known(name: String?): String? = name?.trim()?.takeIf(String::isNotEmpty)
}

/** This person as [chat] shows them: with the name they go by there. */
fun PublicProfile.shownIn(chat: Chat?): PublicProfile = copy(displayName = ThreadNames.resolve(chat, this).name)
