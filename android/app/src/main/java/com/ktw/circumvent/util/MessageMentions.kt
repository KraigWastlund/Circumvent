package com.ktw.circumvent.util

import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.PublicProfile
import java.text.Normalizer
import java.util.Locale

/**
 * Someone who can be mentioned: another member of the group.
 *
 * @property name What they are called in this chat.
 * @property otherNames Their Display Name for all chats and their regular name, where different.
 * @property firstName Of the regular name. Not of a Display Name: "The Boss" isn't meant by every "the".
 */
data class MentionCandidate(
    val uid: String,
    val name: String,
    val otherNames: Set<String> = emptySet(),
    val firstName: String? = null,
    val avatarColor: String = AvatarPalette.colors.first(),
    val photoURL: String? = null,
) {
    val names: List<String> get() = listOf(name) + otherNames + listOfNotNull(firstName)
}

/** What to offer above the message box. Text from [start] to [end], the cursor, is replaced by a picked name. */
data class MentionHelp(
    val start: Int,
    val end: Int,
    val people: List<MentionCandidate>,
    /** The name at the cursor became a mention by itself; this offers to undo that. */
    val detected: DetectedMention? = null,
) {
    /** What takes the place of the typed part in [text]. Always with an @, which older app versions need. */
    fun replacement(text: String, person: MentionCandidate): String {
        val space = if (text.getOrNull(end)?.isWhitespace() == true) "" else " "
        return "@" + person.name + space
    }
}

data class DetectedMention(val written: String, val uids: Set<String>)

/**
 * Mentions of group members, like MessageMentions.swift on the iPhone.
 *
 * A mention is a person's name in the text, with or without an @ in front. A message's `mentions`
 * field lists who was mentioned: uid -> the name as written, without the @. The onMessageCreated
 * Cloud Function notifies them even if they muted the chat, and the thread highlights the names.
 */
object MessageMentions {
    /** Firestore field; `firebase/firestore.rules` checks its shape. */
    const val FIELD = "mentions"

    /** Most the rules allow. */
    private const val MAX_PEOPLE = 16

    /** Letters of a name typed without an @ before people are suggested. */
    private const val MIN_TYPED = 3
    private const val MIN_NAME = 2

    private class Hit(val start: Int, val end: Int, val hasAt: Boolean, val written: String)

    /** The other members of a group whose name is known, by name. Nobody in a one-to-one chat. */
    fun candidates(chat: Chat?, currentUid: String?, profileOf: (String) -> PublicProfile?): List<MentionCandidate> {
        if (chat?.isGroup != true) return emptyList()
        return chat.memberIds.filter { it != currentUid }.mapNotNull { uid ->
            val profile = profileOf(uid)?.takeIf { it.displayName != AccountDeletion.DELETED_NAME }
                ?: return@mapNotNull null
            val name = ThreadNames.known(ThreadNames.resolve(chat, profile).name) ?: return@mapNotNull null
            val regular = ThreadNames.known(profile.displayName)
            MentionCandidate(
                uid = uid,
                name = name,
                otherNames = setOfNotNull(ThreadNames.known(profile.chatDisplayName), regular) - name,
                firstName = regular?.split(whitespace)?.takeIf { it.size > 1 }?.first(),
                avatarColor = profile.avatarColor,
                photoURL = profile.photoURL,
            )
        }.sortedBy { folded(it.name) }
    }

    /** Skips anything that isn't a name: it comes from other devices. */
    fun decode(value: Any?): Map<String, String> = buildMap {
        (value as? Map<*, *>)?.forEach { (uid, name) ->
            if (uid is String && name is String && name.isNotBlank()) put(uid, name)
        }
    }

    // Finding

    /**
     * Who is mentioned in [text], with the name as it is written there.
     *
     * @param plain People whose name without an @ is just a word: the writer said so.
     */
    fun mentioned(text: String, people: List<MentionCandidate>, plain: Set<String> = emptySet()): Map<String, String> {
        if (people.isEmpty()) return emptyMap()
        val result = linkedMapOf<String, String>()
        // Those with an @ are certain, so they decide which spelling is highlighted.
        find(text, people.flatMapTo(mutableSetOf()) { it.names }).sortedByDescending { it.hasAt }.forEach { hit ->
            peopleNamed(hit.written, people).forEach { uid ->
                if ((hit.hasAt || uid !in plain) && result.size < MAX_PEOPLE) result.putIfAbsent(uid, hit.written)
            }
        }
        return result
    }

    /** Everyone who goes by that name in the chat; else the only person with that other name, or first name. */
    private fun peopleNamed(written: String, people: List<MentionCandidate>): List<String> {
        fun isWritten(name: String?) = name.equals(written, ignoreCase = true)
        return people.filter { isWritten(it.name) }
            .ifEmpty { people.filter { it.otherNames.any(::isWritten) }.takeIf { it.size == 1 }.orEmpty() }
            .ifEmpty { people.filter { isWritten(it.firstName) }.takeIf { it.size == 1 }.orEmpty() }
            .map { it.uid }
    }

    /**
     * Where the [names] of a message's mentions stand in [text], including the @. A name that has an
     * @ somewhere is highlighted only there, so "will" stays a word in "@Will will you come?".
     */
    fun ranges(text: String, names: Collection<String>): List<IntRange> {
        val hits = find(text, names)
        val withAt = hits.filter { it.hasAt }.mapTo(mutableSetOf()) { it.written.lowercase(Locale.ROOT) }
        return hits.filter { it.hasAt || it.written.lowercase(Locale.ROOT) !in withAt }.map { it.start until it.end }
    }

    /** Whole words only, never overlapping. Of names that start the same, the longest wins. */
    private fun find(text: String, names: Collection<String>): List<Hit> {
        val wanted = names.filter { it.isNotBlank() }.sortedByDescending { it.length }
        if (wanted.isEmpty()) return emptyList()
        val hits = mutableListOf<Hit>()
        var position = 0
        while (position < text.length) {
            val hasAt = text[position] == '@'
            val start = if (hasAt) position + 1 else position
            val name = if (hasLetterBefore(text, position)) {
                null
            } else {
                wanted.firstOrNull {
                    text.startsWith(it, start, ignoreCase = true) && !hasLetterAt(text, start + it.length) &&
                        (hasAt || it.length >= MIN_NAME && isWordOfItsOwn(text, start, start + it.length))
                }
            }
            if (name == null) {
                position++
            } else {
                val end = start + name.length
                hits += Hit(position, end, hasAt, text.substring(start, end))
                position = end
            }
        }
        if (hits.isEmpty()) return hits
        // Part of an address: ann@example.com, or example.com/@Ann.
        val links = MessageLinks.find(text)
        return hits.filter { hit ->
            links.none { if (hit.hasAt) it.start < hit.start && hit.start < it.end else it.start < hit.end && hit.start < it.end }
        }
    }

    /** Not #Ann, Ann@home or Ann-Marie. For names without an @. */
    private fun isWordOfItsOwn(text: String, start: Int, end: Int): Boolean =
        text.getOrNull(start - 1) !in setOf('@', '#') && text.getOrNull(end) != '@' &&
            !(text.getOrNull(start - 1) in joiners && hasLetterBefore(text, start - 1)) &&
            !(text.getOrNull(end) in joiners && hasLetterAt(text, end + 1))

    private val joiners = setOf('-', '_')

    // Typing

    /** What to offer with the cursor at [cursor]; null for nothing. */
    fun help(
        text: String,
        cursor: Int,
        people: List<MentionCandidate>,
        plain: Set<String> = emptySet(),
    ): MentionHelp? {
        if (people.isEmpty() || cursor !in 0..text.length) return null
        val mentions = mentioned(text, people, plain)
        val here = ranges(text, mentions.values).firstOrNull { cursor in it.first..it.last + 1 }
        val written = here?.let { text.substring(it.first, it.last + 1) }
        // Both for the person whose name is complete, and for undoing that.
        val done = written?.removePrefix("@")?.let { name -> mentions.filterValues { it.equals(name, ignoreCase = true) }.keys }
            .orEmpty()
        val detected = written?.takeIf { !it.startsWith("@") }?.let { DetectedMention(it, done) }
        // In the middle of a word, someone is correcting it.
        val offer = if (hasLetterAt(text, cursor)) {
            null
        } else {
            suggestionsAfterAt(text, cursor, people) ?: suggestionsForWord(text, cursor, people, plain)
        }
        val others = offer?.people.orEmpty().filter { it.uid !in done }
        if (others.isEmpty() && detected == null) return null
        return MentionHelp(offer?.start ?: cursor, cursor, others, detected)
    }

    private fun suggestionsAfterAt(text: String, cursor: Int, people: List<MentionCandidate>): MentionHelp? {
        val at = text.lastIndexOf('@', cursor - 1)
        if (at < 0 || cursor - at > ThreadNames.MAX_LENGTH + 1 || hasLetterBefore(text, at)) return null
        val typed = text.substring(at + 1, cursor)
        if ('\n' in typed) return null
        val (first, others) = people.filter { person -> person.names.any { startsWith(it, typed) || laterWordStartsWith(it, typed) } }
            .partition { person -> person.names.any { startsWith(it, typed) } }
        return MentionHelp(at, cursor, first + others).takeIf { it.people.isNotEmpty() }
    }

    /** The start of a name, from the beginning of a word up to the cursor. */
    private fun suggestionsForWord(
        text: String,
        cursor: Int,
        people: List<MentionCandidate>,
        plain: Set<String>,
    ): MentionHelp? {
        if (cursor == 0 || text[cursor - 1].isWhitespace()) return null
        val line = text.lastIndexOf('\n', cursor - 1) + 1
        // From the left, so "Ann Sm" is one name.
        for (start in maxOf(line, cursor - ThreadNames.MAX_LENGTH)..cursor - MIN_TYPED) {
            if (!hasLetterAt(text, start) || hasLetterBefore(text, start)) continue
            if (start > 0 && (text[start - 1] == '@' || text[start - 1] == '#')) continue
            val typed = text.substring(start, cursor)
            val found = people.filter { person -> person.uid !in plain && person.names.any { startsWith(it, typed) } }
            if (found.isNotEmpty()) return MentionHelp(start, cursor, found)
        }
        return null
    }

    private fun startsWith(name: String, typed: String) = folded(name).startsWith(folded(typed))

    private fun laterWordStartsWith(name: String, typed: String): Boolean {
        val words = folded(name)
        val start = folded(typed)
        return words.indices.any { it > 0 && words[it - 1].isWhitespace() && words.startsWith(start, it) }
    }

    /** "Zoë" is also found by typing "zoe". */
    private fun folded(name: String): String =
        Normalizer.normalize(name, Normalizer.Form.NFD).replace(marks, "").lowercase(Locale.ROOT)

    private val marks = Regex("\\p{Mn}+")

    private val whitespace = Regex("\\s+")

    private fun hasLetterBefore(text: String, at: Int): Boolean =
        at > 0 && Character.isLetterOrDigit(text.codePointBefore(at))

    private fun hasLetterAt(text: String, at: Int): Boolean =
        at < text.length && Character.isLetterOrDigit(text.codePointAt(at))
}
