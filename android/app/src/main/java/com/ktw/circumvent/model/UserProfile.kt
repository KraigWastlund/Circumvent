package com.ktw.circumvent.model

import com.ktw.circumvent.util.RgbColor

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
    /** [name] is read aloud by TalkBack. */
    data class Preset(val hex: String, val name: String)

    val presets = listOf(
        Preset("#2E6150", "Teal"),
        Preset("#C45C26", "Orange"),
        Preset("#2F5D8C", "Blue"),
        Preset("#8C3A5A", "Plum"),
        Preset("#6B5B2A", "Olive"),
        Preset("#3D6B4F", "Green"),
        Preset("#4A4E8C", "Indigo"),
        Preset("#8C4A32", "Brown"),
    )

    val colors = presets.map { it.hex }

    /** The preset with this color, or null for a custom one. */
    fun preset(hex: String): Preset? = presets.firstOrNull { it.hex.equals(hex, ignoreCase = true) }

    /** Initials stay white, as on every preset, until the color is too light for them. */
    fun usesDarkInitials(hex: String): Boolean {
        val rgb = RgbColor.parse(hex) ?: return false
        return rgb.contrastWithWhite < 3
    }

    fun initials(name: String): String {
        val parts = name.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }.take(2)
        val value = parts.mapNotNull { it.firstOrNull()?.uppercaseChar() }.joinToString("")
        return value.ifEmpty { "?" }
    }
}
