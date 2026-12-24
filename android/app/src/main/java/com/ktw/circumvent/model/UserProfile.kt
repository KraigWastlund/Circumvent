package com.ktw.circumvent.model

import com.ktw.circumvent.util.RgbColor

data class UserProfile(
    val uid: String,
    val phoneNumber: String,
    val displayName: String,
    val avatarColor: String,
    val photoURL: String? = null,
    val fcmTokens: Map<String, String> = emptyMap(),
    /** How often this person added each reaction. Private to them. */
    val reactionCounts: Map<Tapback, Int> = emptyMap(),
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

/** What was changed in Settings; null for what wasn't touched. */
data class ProfileEdit(val displayName: String? = null, val avatarColor: String? = null) {
    /** False for a changed name that can't be saved. */
    val hasValidName: Boolean get() = displayName == null || isValidName(displayName)

    /**
     * The profile to save, or null if nothing changed. A name that can't be saved keeps the old
     * one, so it doesn't hold back a new color.
     */
    fun appliedTo(saved: UserProfile): UserProfile? {
        val name = displayName?.trim()?.takeIf(::isValidName) ?: saved.displayName
        val color = avatarColor?.takeUnless { it.equals(saved.avatarColor, ignoreCase = true) } ?: saved.avatarColor
        return saved.copy(displayName = name, avatarColor = color).takeIf { it != saved }
    }

    companion object {
        const val INVALID_NAME = "Enter a name between 1 and 40 characters."

        fun isValidName(name: String): Boolean = name.trim().length in 1..40
    }
}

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
