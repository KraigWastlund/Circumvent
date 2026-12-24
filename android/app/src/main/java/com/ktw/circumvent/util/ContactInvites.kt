package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.model.notYetIn
import kotlinx.coroutines.CancellationException

/** "Choose from Contacts" in Group info: invites picked contacts to a group that already exists. */
data class ContactInvites(
    val isWorking: Boolean = false,
    /** Picked people who aren't on Yak Yak. They can be sent a message about it. */
    val invitees: List<Invitee> = emptyList(),
    /** Who was invited, and who didn't need it. */
    val status: String? = null,
    val error: String? = null,
) {
    /** While the picked people are looked up and invited. */
    fun working(): ContactInvites = copy(isWorking = true, status = null, error = null)

    fun failed(message: String): ContactInvites = copy(isWorking = false, status = null, error = message)

    fun removingInvitee(e164: String): ContactInvites = copy(invitees = invitees.filterNot { it.e164 == e164 })

    /**
     * Looks up [picks] and invites those who are on Yak Yak, one at a time so that one refusal
     * doesn't stop the others. The server checks the same things again.
     */
    suspend fun inviting(
        picks: List<ContactPick>,
        ownPhone: String?,
        chat: Chat,
        invites: List<GroupInvite>,
        lookup: suspend (String) -> PhoneLookup?,
        invite: suspend (uid: String) -> Unit,
        errorText: (Throwable) -> String,
    ): ContactInvites {
        val added = NewChatPeople(invitees = invitees).addingPicks(picks.map(::withoutNumberAsName), ownPhone, lookup)
        val alreadyInvited = invites.notYetIn(chat).map { it.uid }.toSet()
        var room = NewChatPeople.MAX_MEMBERS - chat.memberIds.size - alreadyInvited.size
        val invited = mutableListOf<String>()
        val members = mutableListOf<String>()
        val waiting = mutableListOf<String>()
        val noRoom = mutableListOf<String>()
        val problems = mutableListOf<String>()
        for (person in added.people.recipients) {
            when {
                chat.isMember(person.uid) -> members += person.displayName
                person.uid in alreadyInvited -> waiting += person.displayName
                room <= 0 -> noRoom += person.displayName
                else -> try {
                    invite(person.uid)
                    room -= 1
                    invited += person.displayName
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    problems += "Couldn't invite ${person.displayName}. ${errorText(error)}"
                }
            }
        }
        val statuses = listOfNotNull(
            sentence(invited) { names, _ -> "Invited $names." },
            sentence(members) { names, are -> "$names $are already in this group." },
            sentence(waiting) { names, are -> "$names $are already invited." },
            "That's your own number.".takeIf { picks.isNotEmpty() && picks.all { it.isOnly(ownPhone) } },
        )
        val errors = listOfNotNull(added.error) + problems + listOfNotNull(
            sentence(noRoom) { names, _ ->
                "No room to invite $names. A group can have up to ${NewChatPeople.MAX_MEMBERS} people, " +
                    "counting open invites."
            },
        )
        return ContactInvites(
            invitees = added.people.invitees,
            status = statuses.joinToString("\n").ifEmpty { null },
            error = errors.joinToString("\n").ifEmpty { null },
        )
    }

    companion object {
        const val NAMELESS = "a contact without a name"

        /** Contacts gives a nameless person's number as their name, and Group info shows no numbers. */
        private fun withoutNumberAsName(pick: ContactPick): ContactPick =
            if (pick.name.any(Char::isDigit) && pick.name.none(Char::isLetter)) pick.copy(name = NAMELESS) else pick

        private fun ContactPick.isOnly(phone: String?): Boolean =
            phone != null && numbers.mapNotNull { PhoneNumberNormalizer.normalize(it) }.distinct() == listOf(phone)

        private fun sentence(names: List<String>, text: (names: String, are: String) -> String): String? =
            if (names.isEmpty()) null else text(NewChatPeople.joined(names), if (names.size == 1) "is" else "are")
    }
}
