package com.ktw.circumvent.util

/** Someone found by name. The server sends only these fields, never a phone number. */
data class DirectoryPerson(
    val uid: String,
    val displayName: String,
    val avatarColor: String,
    val photoURL: String? = null,
)

/** Rules for "Search by name" in Group info. The server enforces the same limits. */
object MemberSearch {
    const val MIN_QUERY_LENGTH = 2
    const val MAX_QUERY_LENGTH = 40

    /** The search waits for this long a pause in typing. */
    const val DEBOUNCE_MS = 300L

    /** The query to send, or null while it is too short. Counts characters as the server does. */
    fun searchableQuery(raw: String): String? {
        val trimmed = raw.trim()
        val length = trimmed.codePointCount(0, trimmed.length)
        return when {
            length < MIN_QUERY_LENGTH -> null
            length > MAX_QUERY_LENGTH -> trimmed.substring(0, trimmed.offsetByCodePoints(0, MAX_QUERY_LENGTH))
            else -> trimmed
        }
    }
}

/** The name search in Group info: what was typed, who was found, and how inviting them went. */
data class MemberSearchState(
    val query: String = "",
    val results: List<DirectoryPerson> = emptyList(),
    val isSearching: Boolean = false,
    /** The person whose invite is being sent. */
    val invitingUid: String? = null,
    val status: String? = null,
    val error: String? = null,
) {
    /** What was found stays while typing on, until the next search is done. */
    fun typing(value: String): MemberSearchState =
        if (MemberSearch.searchableQuery(value) == null) {
            MemberSearchState(query = value, invitingUid = invitingUid)
        } else {
            copy(query = value)
        }

    fun searching(): MemberSearchState = copy(isSearching = true, status = null, error = null)

    /** The answer for [searched], ignored if something else has been typed since. */
    fun found(searched: String, people: List<DirectoryPerson>): MemberSearchState = ifCurrent(searched) {
        copy(
            results = people,
            isSearching = false,
            status = if (people.isEmpty()) "No one on Yak Yak matches “$searched”." else null,
            error = null,
        )
    }

    fun failed(searched: String, message: String): MemberSearchState = ifCurrent(searched) {
        copy(results = emptyList(), isSearching = false, status = null, error = message)
    }

    private fun ifCurrent(searched: String, change: () -> MemberSearchState): MemberSearchState =
        if (MemberSearch.searchableQuery(query) == searched) change() else this
}
