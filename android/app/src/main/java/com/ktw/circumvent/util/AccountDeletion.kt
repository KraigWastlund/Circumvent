package com.ktw.circumvent.util

import com.ktw.circumvent.model.PublicProfile

/** Where deleting the user's own account stands. Anything but [Idle] replaces the whole app. */
sealed interface AccountDeletion {
    data object Idle : AccountDeletion
    data object Deleting : AccountDeletion
    data class Failed(val message: String) : AccountDeletion

    /**
     * The server started deleting this account earlier, or from another phone, but its sign-in
     * still works. It can only be finished.
     */
    data object Unfinished : AccountDeletion

    companion object {
        const val WARNING = "This permanently deletes your profile, photo and phone number, and takes you out of " +
            "your groups. People won't be able to find you. Messages and photos you already sent " +
            "stay in other people's chats. This can't be undone."

        /** Name shown for someone whose profile is gone. Matches DELETED_ACCOUNT_LABEL in `deleteMyAccount`. */
        const val DELETED_NAME = "Deleted account"
        private const val DELETED_COLOR = "#8E8E93"

        fun deletedProfile(uid: String) = PublicProfile(uid, DELETED_NAME, DELETED_COLOR, updatedAtEpochMs = 0)
    }
}
