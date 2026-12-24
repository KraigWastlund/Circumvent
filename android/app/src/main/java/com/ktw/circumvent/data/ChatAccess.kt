package com.ktw.circumvent.data

import com.google.firebase.firestore.FirebaseFirestoreException
import com.ktw.circumvent.model.Chat

/** Whether the current user can still use a chat they opened. */
object ChatAccess {
    /**
     * Only the server can say access is lost, or that it is back. This phone's copy says neither:
     * it is all there is offline, and it can be from before the user left or was added back.
     */
    fun isLost(wasLost: Boolean, reading: Reading<Chat?>, uid: String): Boolean = when (reading) {
        Reading.Unresolved -> wasLost
        is Reading.Value -> if (reading.fromCache) wasLost else uid !in reading.value?.memberIds.orEmpty()
    }

    /**
     * Error line for something that didn't work in a chat, without Firestore's raw "permissions" text.
     * A refusal can mean a block. It reads the same whoever blocked whom, so nobody is told they were blocked.
     */
    fun errorText(what: String, denied: Boolean, message: String?): String = when {
        denied -> "Couldn't $what. You can't do that in this chat right now."
        else -> "Couldn't $what. ${message ?: "Please try again."}"
    }

    fun errorText(what: String, error: Throwable): String = errorText(what, error.isPermissionDenied, error.message)
}

val Throwable.isPermissionDenied: Boolean
    get() = (this as? FirebaseFirestoreException)?.code == FirebaseFirestoreException.Code.PERMISSION_DENIED
