package com.ktw.circumvent

import com.ktw.circumvent.model.ProfileEdit
import com.ktw.circumvent.model.UserProfile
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
    fun onlyAChangedNameCanBeInvalid() {
        assertTrue(ProfileEdit().hasValidName)
        assertTrue(ProfileEdit("x".repeat(40)).hasValidName)
        assertFalse(ProfileEdit(" ").hasValidName)
        assertFalse(ProfileEdit("x".repeat(41)).hasValidName)
    }
}
