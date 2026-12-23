package com.ktw.circumvent.model

data class UserProfile(
    val uid: String,
    val phoneNumber: String,
    val displayName: String,
    val avatarColor: String,
    val photoURL: String? = null,
    val fcmTokens: Map<String, String> = emptyMap(),
    val createdAtEpochMs: Long,
    val updatedAtEpochMs: Long,
) {
    val initials: String get() = AvatarPalette.initials(displayName)
}

data class PublicProfile(
    val uid: String,
    val displayName: String,
    val avatarColor: String,
    val updatedAtEpochMs: Long,
    val photoURL: String? = null,
) {
    val initials: String get() = AvatarPalette.initials(displayName)
}

/** What others see of this profile. */
fun UserProfile.publicCard() = PublicProfile(uid, displayName, avatarColor, updatedAtEpochMs, photoURL)

data class PhoneLookup(
    val e164: String,
    val uid: String,
    val displayName: String,
)

object AvatarPalette {
    val colors = listOf(
        "#2E6150",
        "#C45C26",
        "#2F5D8C",
        "#8C3A5A",
        "#6B5B2A",
        "#3D6B4F",
        "#4A4E8C",
        "#8C4A32",
    )

    fun initials(name: String): String {
        val parts = name.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }.take(2)
        val value = parts.mapNotNull { it.firstOrNull()?.uppercaseChar() }.joinToString("")
        return value.ifEmpty { "?" }
    }
}
