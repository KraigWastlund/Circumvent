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
        photoURL: String? = null,
        bubbleTextColor: String? = null,
    ): Map<String, Any> = mapOf(
        "uid" to uid,
        "phoneNumber" to phoneNumber,
        "displayName" to displayName,
        "avatarColor" to avatarColor,
        "fcmTokens" to emptyMap<String, String>(),
        "createdAt" to now,
        "updatedAt" to now,
    ) + listOfNotNull(
        photoURL?.let { "photoURL" to it },
        bubbleTextColor?.let { "bubbleTextColor" to it },
    )

    /** For both `users/{uid}` and the public card. [photoURL] is the marker for deleting it when removed. */
    fun photoUpdate(photoURL: Any, now: Any): Map<String, Any> = mapOf("photoURL" to photoURL, "updatedAt" to now)

    /**
     * An update, not a full write: fields left out here, such as `photoURL`, stay as they are.
     * [bubbleTextColor] is the marker for deleting it for Auto, and so is [chatDisplayName] for none.
     */
    fun userUpdate(
        displayName: String,
        avatarColor: String,
        bubbleTextColor: Any,
        chatDisplayName: Any,
        now: Any,
    ): Map<String, Any> = mapOf(
        "displayName" to displayName,
        "avatarColor" to avatarColor,
        "bubbleTextColor" to bubbleTextColor,
        "chatDisplayName" to chatDisplayName,
        "updatedAt" to now,
    )

    /**
     * The whole public card, replacing the old one. `users/{uid}` is the source of truth for the
     * photo, so it is copied from [existing]: a new name or color never wipes the photo, and a
     * removed photo doesn't stay on the card. [initialPhotoURL] is for a profile that is being created.
     */
    fun publicCard(
        uid: String,
        displayName: String,
        avatarColor: String,
        existing: UserProfile?,
        now: Any,
        initialPhotoURL: String? = null,
        bubbleTextColor: String? = null,
        chatDisplayName: String? = null,
    ): Map<String, Any> = buildMap {
        put("uid", uid)
        put("displayName", displayName)
        put("avatarColor", avatarColor)
        put("updatedAt", now)
        (if (existing != null) existing.photoURL else initialPhotoURL)?.let { put("photoURL", it) }
        bubbleTextColor?.let { put("bubbleTextColor", it) }
        chatDisplayName?.let { put("chatDisplayName", it) }
    }
}
