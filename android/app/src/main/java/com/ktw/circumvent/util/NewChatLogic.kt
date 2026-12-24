package com.ktw.circumvent.util

import com.ktw.circumvent.model.PhoneLookup
import kotlinx.coroutines.CancellationException

/** One phone number read from the contact picker. [contactKey] is the same for all of a person's numbers. */
data class ContactRow(
    val contactKey: String,
    val name: String?,
    val number: String,
    val isMobile: Boolean,
)

/** Someone picked from Contacts: their name and the numbers picked for them, mobile numbers first. */
data class ContactPick(val name: String, val numbers: List<String>) {
    companion object {
        fun fromRows(rows: List<ContactRow>): List<ContactPick> =
            rows.groupBy { it.contactKey }.values.map { person ->
                val numbers = person.sortedByDescending { it.isMobile }.map { it.number }
                ContactPick(
                    name = person.firstNotNullOfOrNull { row -> row.name?.trim()?.takeIf(String::isNotEmpty) }
                        ?: numbers.first(),
                    numbers = numbers,
                )
            }
    }
}

/** Someone who isn't on Yak Yak yet, shown in New chat with an Invite button. */
data class Invitee(
    /** The contact's name. Null when the number was typed in. */
    val name: String?,
    val e164: String,
) {
    val label: String get() = name ?: PhoneNumberNormalizer.prettyE164(e164)
}

/** The people chosen in New chat: those who can be in the chat, and those who can only be invited. */
data class NewChatPeople(
    val recipients: List<PhoneLookup> = emptyList(),
    val invitees: List<Invitee> = emptyList(),
) {
    /** What adding people came to. [error] is about anyone who couldn't be added or invited. */
    data class Added(
        val people: NewChatPeople,
        val error: String? = null,
        /** The typed number was dealt with, so the box can be emptied. */
        val clearsInput: Boolean = false,
        /** The typed person can be in the chat, so Start can go ahead. */
        val inChat: Boolean = false,
    )

    /** Why a chat with these people would be refused, or null. */
    val sizeError: String?
        get() = if (recipients.size < MAX_MEMBERS) {
            null
        } else {
            "A chat can have up to $MAX_MEMBERS people, including you. Remove someone to start."
        }

    fun adding(lookup: PhoneLookup): NewChatPeople = NewChatPeople(
        recipients = if (recipients.any { it.uid == lookup.uid }) recipients else recipients + lookup,
        // They may have joined since they were first looked up.
        invitees = invitees.filterNot { it.e164 == lookup.e164 },
    )

    fun adding(invitee: Invitee): NewChatPeople =
        if (invitees.any { it.e164 == invitee.e164 }) this else copy(invitees = invitees + invitee)

    fun removingRecipient(uid: String): NewChatPeople = copy(recipients = recipients.filterNot { it.uid == uid })

    fun removingInvitee(e164: String): NewChatPeople = copy(invitees = invitees.filterNot { it.e164 == e164 })

    /** Start works with someone added, or with a usable number still in the box. */
    fun canStart(phoneInput: String): Boolean =
        recipients.isNotEmpty() || PhoneNumberNormalizer.normalize(phoneInput) != null

    /** Adds the typed number to the chat, or to the invites when it isn't on Yak Yak. */
    suspend fun addingTyped(
        phoneInput: String,
        ownPhone: String?,
        lookup: suspend (String) -> PhoneLookup?,
    ): Added {
        val e164 = PhoneNumberNormalizer.normalize(phoneInput)
            ?: return Added(this, error = "Enter a valid phone number.")
        if (e164 == ownPhone) return Added(this, error = "That's your own number.")
        val found = try {
            lookup(e164)
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            return Added(this, error = "Couldn't check that number. Check your connection and try again.")
        }
        val people = if (found != null) adding(found) else adding(Invitee(name = null, e164 = e164))
        return Added(people, clearsInput = true, inChat = found != null)
    }

    /**
     * Looks up each picked contact by their numbers. The first number that is on Yak Yak wins; when
     * none is, the contact's first usable number becomes an invite.
     */
    suspend fun addingPicks(
        picks: List<ContactPick>,
        ownPhone: String?,
        lookup: suspend (String) -> PhoneLookup?,
    ): Added {
        var people = this
        val unusable = mutableListOf<String>()
        val unchecked = mutableListOf<String>()
        for (pick in picks) {
            val numbers = pick.numbers.mapNotNull { PhoneNumberNormalizer.normalize(it) }.distinct()
            val others = numbers.filter { it != ownPhone }
            if (others.isEmpty()) {
                // A contact with only our own number is our own card: nothing to add or report.
                if (numbers.isEmpty()) unusable += pick.name
                continue
            }
            try {
                val found = others.firstNotNullOfOrNull { lookup(it) }
                people = if (found != null) people.adding(found) else people.adding(Invitee(pick.name, others.first()))
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                unchecked += pick.name
            }
        }
        val messages = listOfNotNull(
            unusable.takeIf { it.isNotEmpty() }
                ?.let { "No usable phone number for ${joined(it)}. Type it in with the area code." },
            unchecked.takeIf { it.isNotEmpty() }
                ?.let { "Couldn't check ${joined(it)}. Check your connection and try again." },
        )
        return Added(people, error = messages.joinToString("\n").ifEmpty { null })
    }

    companion object {
        /** The most members firestore.rules allows in a chat, counting the person who starts it. */
        const val MAX_MEMBERS = 16

        /** "Sam, Pat, and Alex". */
        fun joined(names: List<String>): String = when (names.size) {
            1 -> names[0]
            2 -> "${names[0]} and ${names[1]}"
            else -> names.dropLast(1).joinToString(", ") + ", and " + names.last()
        }
    }
}

object InviteMessage {
    /** The ready-made invitation, the same as on the iPhone. There is no store link to give yet. */
    const val TEXT = "I'm on Yak Yak, a simple messaging app, and I'd like to chat with you there. " +
        "Reply and I'll help you get it."
}
