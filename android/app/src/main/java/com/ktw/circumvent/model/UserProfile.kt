package com.ktw.circumvent.model

import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.ThreadNames

data class UserProfile(
    val uid: String,
    val phoneNumber: String,
    val displayName: String,
    val avatarColor: String,
    val photoURL: String? = null,
    /** The font color of this person's message bubbles; null is Auto, black or white. */
    val bubbleTextColor: String? = null,
    /** The optional Display Name: shown in chats instead of [displayName]. See `ThreadNames`. */
    val chatDisplayName: String? = null,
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
    /** See [UserProfile.bubbleTextColor]. */
    val bubbleTextColor: String? = null,
    /** See [UserProfile.chatDisplayName]. */
    val chatDisplayName: String? = null,
) {
    val initials: String get() = AvatarPalette.initials(displayName)
}

/** What others see of this profile. */
fun UserProfile.publicCard() =
    PublicProfile(uid, displayName, avatarColor, updatedAtEpochMs, photoURL, bubbleTextColor, chatDisplayName)

/**
 * What was changed in Settings; null for what wasn't touched. [bubbleTextColor] is [AUTO] to go
 * back to Auto, and a blank [chatDisplayName] removes the optional Display Name.
 */
data class ProfileEdit(
    val displayName: String? = null,
    val avatarColor: String? = null,
    val bubbleTextColor: String? = null,
    val chatDisplayName: String? = null,
) {
    /** False for a changed name that can't be saved. */
    val hasValidName: Boolean get() = displayName == null || isValidName(displayName)

    /** The same for the optional Display Name, which may be blank. */
    val hasValidChatName: Boolean get() = ThreadNames.isValid(chatDisplayName.orEmpty())

    /**
     * The profile to save, or null if nothing changed. A name that can't be saved keeps the old
     * one, so it doesn't hold back a new color.
     */
    fun appliedTo(saved: UserProfile): UserProfile? {
        val name = displayName?.trim()?.takeIf(::isValidName) ?: saved.displayName
        val color = avatarColor?.takeUnless { it.equals(saved.avatarColor, ignoreCase = true) } ?: saved.avatarColor
        val textColor = textColorOver(saved.bubbleTextColor)
            .let { if (it.equals(saved.bubbleTextColor, ignoreCase = true)) saved.bubbleTextColor else it }
        val chatName = if (chatDisplayName != null && hasValidChatName) {
            ThreadNames.known(chatDisplayName)
        } else {
            saved.chatDisplayName
        }
        return saved.copy(
            displayName = name,
            avatarColor = color,
            bubbleTextColor = textColor,
            chatDisplayName = chatName,
        ).takeIf { it != saved }
    }

    /** The font color with this edit made to [saved]; null is Auto. */
    fun textColorOver(saved: String?): String? = when (bubbleTextColor) {
        null -> saved
        AUTO -> null
        else -> bubbleTextColor
    }

    companion object {
        /** Different from null, which means the font color wasn't touched. */
        const val AUTO = "auto"

        const val INVALID_NAME = "Enter a name between 1 and 40 characters."

        fun isValidName(name: String): Boolean = name.trim().length in 1..40
    }
}

/** Font colors for message bubbles: some for dark bubbles, some for light ones. The same as on the iPhone. */
object BubbleTextPalette {
    val presets = listOf(
        AvatarPalette.Preset("#FFFFFF", "White"),
        AvatarPalette.Preset("#000000", "Black"),
        AvatarPalette.Preset("#FFF1D0", "Cream"),
        AvatarPalette.Preset("#FFE066", "Yellow"),
        AvatarPalette.Preset("#FFC2D4", "Pink"),
        AvatarPalette.Preset("#BDE3FF", "Light blue"),
        AvatarPalette.Preset("#C4F2D0", "Mint"),
        AvatarPalette.Preset("#1B2A4A", "Navy"),
        AvatarPalette.Preset("#5A1230", "Burgundy"),
    )

    /** Below this, the profile says that the words may be hard to read. */
    private const val MIN_CONTRAST = 3.0

    fun preset(hex: String): AvatarPalette.Preset? = presets.firstOrNull { it.hex.equals(hex, ignoreCase = true) }

    /** Whether words in the picked color hardly stand out from the bubble. Never for Auto (null). */
    fun isHardToRead(textHex: String?, bubbleHex: String): Boolean {
        val text = textHex?.let(RgbColor::parse) ?: return false
        val bubble = RgbColor.parse(bubbleHex) ?: return false
        return text.contrastWith(bubble) < MIN_CONTRAST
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
