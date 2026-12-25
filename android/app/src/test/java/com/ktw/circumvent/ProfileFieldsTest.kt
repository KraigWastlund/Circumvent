package com.ktw.circumvent

import com.ktw.circumvent.data.ProfileFields
import com.ktw.circumvent.model.UserProfile
import org.junit.Assert.assertEquals
import org.junit.Test

class ProfileFieldsTest {
    @Test
    fun savingKeepsThePhotoOnThePublicCard() {
        assertEquals(
            mapOf(
                "uid" to "alice",
                "displayName" to "Alice B",
                "avatarColor" to "#C45C26",
                "photoURL" to PHOTO,
                "updatedAt" to NOW,
            ),
            ProfileFields.publicCard("alice", "Alice B", "#C45C26", profile(PHOTO), NOW),
        )
    }

    @Test
    fun aRemovedPhotoIsLeftOffThePublicCard() {
        val withoutPhoto = mapOf(
            "uid" to "alice",
            "displayName" to "Alice B",
            "avatarColor" to "#C45C26",
            "updatedAt" to NOW,
        )
        assertEquals(
            withoutPhoto,
            ProfileFields.publicCard("alice", "Alice B", "#C45C26", profile(null), NOW),
        )
        assertEquals(
            withoutPhoto,
            ProfileFields.publicCard("alice", "Alice B", "#C45C26", null, NOW),
        )
    }

    @Test
    fun updatingTheUserLeavesThePhotoAlone() {
        assertEquals(
            mapOf(
                "displayName" to "Alice B",
                "avatarColor" to "#C45C26",
                "bubbleTextColor" to "#FFE680",
                "chatDisplayName" to "Ali",
                "updatedAt" to NOW,
            ),
            ProfileFields.userUpdate("Alice B", "#C45C26", "#FFE680", "Ali", NOW),
        )
    }

    @Test
    fun aPickedFontColorIsOnBothDocuments() {
        val user = ProfileFields.newUser("alice", "+15550100100", "Alice", "#2E6150", NOW, bubbleTextColor = "#FFE680")
        val card = ProfileFields.publicCard("alice", "Alice", "#2E6150", profile(PHOTO), NOW, bubbleTextColor = "#FFE680")
        assertEquals("#FFE680", user["bubbleTextColor"])
        assertEquals("#FFE680", card["bubbleTextColor"])
        assertEquals(PHOTO, card["photoURL"])
    }

    @Test
    fun theDisplayNameIsOnThePublicCardBesideTheName() {
        val card = ProfileFields.publicCard("alice", "Alice", "#2E6150", profile(PHOTO), NOW, chatDisplayName = "Ali")
        assertEquals("Alice", card["displayName"])
        assertEquals("Ali", card["chatDisplayName"])
    }

    @Test
    fun aNewUserGetsEveryRequiredField() {
        assertEquals(
            mapOf(
                "uid" to "alice",
                "phoneNumber" to "+15550100100",
                "displayName" to "Alice",
                "avatarColor" to "#2E6150",
                "fcmTokens" to emptyMap<String, String>(),
                "createdAt" to NOW,
                "updatedAt" to NOW,
            ),
            ProfileFields.newUser("alice", "+15550100100", "Alice", "#2E6150", NOW),
        )
    }

    @Test
    fun aPhotoChosenDuringSetupIsOnBothNewDocuments() {
        assertEquals(PHOTO, ProfileFields.newUser("alice", "+15550100100", "Alice", "#2E6150", NOW, PHOTO)["photoURL"])
        assertEquals(PHOTO, ProfileFields.publicCard("alice", "Alice", "#2E6150", null, NOW, PHOTO)["photoURL"])
    }

    @Test
    fun changingThePhotoWritesNothingElse() {
        assertEquals(mapOf("photoURL" to PHOTO, "updatedAt" to NOW), ProfileFields.photoUpdate(PHOTO, NOW))
    }

    private fun profile(photoURL: String?) = UserProfile(
        uid = "alice",
        phoneNumber = "+15550100100",
        displayName = "Alice",
        avatarColor = "#2E6150",
        photoURL = photoURL,
        createdAtEpochMs = 1L,
        updatedAtEpochMs = 1L,
    )

    private companion object {
        const val NOW = "server time"
        const val PHOTO = "https://example.com/alice.jpg"
    }
}
