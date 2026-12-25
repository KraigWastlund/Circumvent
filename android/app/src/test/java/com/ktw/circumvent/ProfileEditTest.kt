package com.ktw.circumvent

import com.ktw.circumvent.model.ProfileEdit
import com.ktw.circumvent.model.UserProfile
import com.ktw.circumvent.model.publicCard
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProfileEditTest {
    private val saved = UserProfile(
        uid = "kraig",
        phoneNumber = "+18015550100",
        displayName = "Kraig",
        avatarColor = "#2E6150",
        createdAtEpochMs = 0,
        updatedAtEpochMs = 0,
    )

    @Test
    fun nothingChangedSavesNothing() {
        assertNull(ProfileEdit().appliedTo(saved))
        assertNull(ProfileEdit(" Kraig ", "#2e6150").appliedTo(saved))
    }

    @Test
    fun aChangedNameOrColorIsSaved() {
        assertEquals(saved.copy(displayName = "Kraig W"), ProfileEdit(displayName = " Kraig W ").appliedTo(saved))
        assertEquals(saved.copy(avatarColor = "#C45C26"), ProfileEdit(avatarColor = "#C45C26").appliedTo(saved))
    }

    @Test
    fun aBadNameKeepsTheOldOneButSavesTheColor() {
        for (name in listOf("", "  ", "x".repeat(41))) {
            assertNull(ProfileEdit(displayName = name).appliedTo(saved))
            assertEquals(saved.copy(avatarColor = "#C45C26"), ProfileEdit(name, "#C45C26").appliedTo(saved))
        }
    }

    @Test
    fun theFontColorCanBePickedAndPutBackToAuto() {
        val yellow = saved.copy(bubbleTextColor = "#FFE680")
        assertEquals(yellow, ProfileEdit(bubbleTextColor = "#FFE680").appliedTo(saved))
        assertEquals(saved, ProfileEdit(bubbleTextColor = ProfileEdit.AUTO).appliedTo(yellow))
        assertNull(ProfileEdit(bubbleTextColor = ProfileEdit.AUTO).appliedTo(saved))
        assertNull(ProfileEdit(bubbleTextColor = "#ffe680").appliedTo(yellow))
    }

    @Test
    fun otherChangesKeepTheFontColor() {
        val yellow = saved.copy(bubbleTextColor = "#FFE680")
        assertNull(ProfileEdit().appliedTo(yellow))
        assertEquals(yellow.copy(avatarColor = "#C45C26"), ProfileEdit(avatarColor = "#C45C26").appliedTo(yellow))
    }

    @Test
    fun othersSeeTheFontColor() {
        assertEquals("#FFE680", saved.copy(bubbleTextColor = "#FFE680").publicCard().bubbleTextColor)
        assertNull(saved.publicCard().bubbleTextColor)
    }

    @Test
    fun onlyAChangedNameCanBeInvalid() {
        assertTrue(ProfileEdit().hasValidName)
        assertTrue(ProfileEdit("x".repeat(40)).hasValidName)
        assertFalse(ProfileEdit(" ").hasValidName)
        assertFalse(ProfileEdit("x".repeat(41)).hasValidName)
    }

    @Test
    fun theDisplayNameIsSetChangedAndCleared() {
        val named = saved.copy(chatDisplayName = "Dad")
        assertEquals(named, ProfileEdit(chatDisplayName = " Dad ").appliedTo(saved))
        assertEquals(saved, ProfileEdit(chatDisplayName = " ").appliedTo(named))
        assertNull(ProfileEdit(chatDisplayName = "").appliedTo(saved))
        // Another edit keeps it, on the public card too.
        val recolored = ProfileEdit(avatarColor = "#C45C26").appliedTo(named)
        assertEquals("Dad", recolored?.chatDisplayName)
        assertEquals("Dad", recolored?.publicCard()?.chatDisplayName)
    }

    @Test
    fun aDisplayNameThatIsTooLongKeepsTheOldOne() {
        val named = saved.copy(chatDisplayName = "Dad")
        val edit = ProfileEdit(avatarColor = "#C45C26", chatDisplayName = "x".repeat(41))
        assertFalse(edit.hasValidChatName)
        assertEquals(named.copy(avatarColor = "#C45C26"), edit.appliedTo(named))
        assertTrue(ProfileEdit(chatDisplayName = "x".repeat(40)).hasValidChatName)
        assertTrue(ProfileEdit(chatDisplayName = " ").hasValidChatName)
    }
}
