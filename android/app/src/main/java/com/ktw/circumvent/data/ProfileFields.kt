package com.ktw.circumvent.data

import com.ktw.circumvent.model.UserProfile

/** The fields written when a profile is saved. [now] is the server timestamp marker. */
object ProfileFields {
    fun newUser(
        uid: String,
        phoneNumber: String,
        displayName: String,
        avatarColor: String,
        now: Any,
    ): Map<String, Any> = mapOf(
        "uid" to uid,
        "phoneNumber" to phoneNumber,
        "displayName" to displayName,
        "avatarColor" to avatarColor,
        "fcmTokens" to emptyMap<String, String>(),
        "createdAt" to now,
        "updatedAt" to now,
    )

    /** An update, not a full write: fields left out here, such as `photoURL`, stay as they are. */
    fun userUpdate(displayName: String, avatarColor: String, now: Any): Map<String, Any> = mapOf(
        "displayName" to displayName,
        "avatarColor" to avatarColor,
        "updatedAt" to now,
    )

    /**
     * The whole public card, replacing the old one. `users/{uid}` is the source of truth for the
     * photo, so it is copied from [existing]: a new name or color never wipes the photo, and a
     * removed photo doesn't stay on the card.
     */
    fun publicCard(
        uid: String,
        displayName: String,
        avatarColor: String,
        existing: UserProfile?,
        now: Any,
    ): Map<String, Any> = buildMap {
        put("uid", uid)
        put("displayName", displayName)
        put("avatarColor", avatarColor)
        put("updatedAt", now)
        existing?.photoURL?.let { put("photoURL", it) }
    }
}
