package com.ktw.circumvent.ui

import com.ktw.circumvent.util.ContactInvites
import com.ktw.circumvent.util.MemberSearchState

/** The Group name field in Group info, which saves when the screen closes. */
data class GroupNameField(
    val text: String,
    /** The group's name as last seen from the server; what [text] is compared with. */
    val savedTitle: String?,
    val isSaving: Boolean = false,
) {
    constructor(savedTitle: String?) : this(savedTitle.orEmpty(), savedTitle)

    /** Ignores outer spaces. Clearing a named group counts: it goes back to the default name. */
    val isChanged: Boolean get() = text.trim() != savedTitle.orEmpty().trim()

    /**
     * Shows a new title from the server unless the person has typed something else. Without this,
     * someone else's rename would look like an edit here and be undone when the screen closes.
     */
    fun followingTitle(updated: String?): GroupNameField = when {
        // The title seen while saving is usually our own write, which may still be rejected.
        isSaving || updated == savedTitle -> this
        isChanged -> copy(savedTitle = updated)
        else -> GroupNameField(updated)
    }

    /**
     * The field after saving [attempted] failed: back to the group's real name, so going Back
     * again leaves the screen. [current] can still be the rejected title for a moment.
     */
    fun afterFailedSave(attempted: String, current: String?): GroupNameField =
        GroupNameField(if (current == attempted) savedTitle else current)

    /** Names the change that was lost. */
    val saveErrorText: String
        get() {
            val name = text.trim()
            return if (name.isEmpty()) {
                "Couldn't remove the group name \"${savedTitle.orEmpty().trim()}\". Please try again."
            } else {
                "Couldn't save the group name \"$name\". Please try again."
            }
        }
}

/** What Group info (or Chat info) shows while it is open. */
data class ChatInfoState(
    val name: GroupNameField,
    val search: MemberSearchState = MemberSearchState(),
    val contacts: ContactInvites = ContactInvites(),
    val phone: String = "",
    val isInviting: Boolean = false,
    val inviteStatus: String? = null,
    val isLeaving: Boolean = false,
    val error: String? = null,
)

/** Shows an error from Group info on that screen, or in the chat if the screen has closed. */
fun ThreadState.withInfoError(message: String): ThreadState =
    if (info != null) copy(info = info.copy(error = message)) else copy(error = message)

/** Closes Group info once [saving] is done, unless it was already closed (and maybe reopened). */
fun ThreadState.closingInfoAfterSave(saving: GroupNameField): ThreadState =
    if (info?.name == saving) copy(info = null) else this

/** Keeps Group info open with the error, or shows it in the chat if the screen has closed. */
fun ThreadState.withFailedNameSave(saving: GroupNameField, attempted: String): ThreadState {
    val reset = if (info?.name == saving) {
        copy(info = info.copy(name = saving.afterFailedSave(attempted, chat?.title)))
    } else {
        this
    }
    return reset.withInfoError(saving.saveErrorText)
}

/** Group info closes with the access, except while leaving: then losing it is the point. */
fun ThreadState.withAccessLost(lost: Boolean): ThreadState = when {
    lost == accessLost -> this
    lost && info?.isLeaving != true -> copy(accessLost = true, info = null, report = null, error = null)
    else -> copy(accessLost = lost, error = null)
}

/** Stays in Group info with the error, unless the user turns out to be out of the group anyway. */
fun ThreadState.withFailedLeave(): ThreadState =
    if (accessLost) {
        copy(left = true)
    } else {
        copy(info = info?.copy(isLeaving = false))
            .withInfoError("Couldn't leave the group. Check your connection and try again.")
    }
