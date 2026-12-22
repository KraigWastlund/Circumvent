package com.ktw.circumvent

import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.PhoneNumberNormalizer
import com.ktw.circumvent.util.RelativeTimestamp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PhoneAndChatTest {
    @Test
    fun usPhoneNormalizationAndFormatting() {
        assertEquals("+15550100123", PhoneNumberNormalizer.normalize("(555) 010-0123"))
        assertEquals("+15550100123", PhoneNumberNormalizer.normalize("5550100123"))
        assertEquals("+15550100123", PhoneNumberNormalizer.normalize("1-555-010-0123"))
        assertEquals("+15550100123", PhoneNumberNormalizer.normalize("+1 555 010 0123"))
        assertEquals("(555) 010-0123", PhoneNumberNormalizer.formatForDisplay("5550100123"))
        assertEquals("(555) 010-0123", PhoneNumberNormalizer.prettyE164("+15550100123"))
    }

    @Test
    fun internationalPhoneNormalization() {
        assertEquals("+447700900123", PhoneNumberNormalizer.normalize("+44 7700 900123"))
        assertNull(PhoneNumberNormalizer.normalize("12345"))
        assertNull(PhoneNumberNormalizer.normalize(""))
        assertTrue(PhoneNumberNormalizer.isValidE164("+15550100123"))
        assertFalse(PhoneNumberNormalizer.isValidE164("5550100123"))
    }

    @Test
    fun deterministicDirectChatIdentity() {
        assertEquals("alice_bob", ChatIdentity.dmKey("bob", "alice"))
        assertEquals("alice_bob", ChatIdentity.dmKey("alice", "bob"))
        assertEquals(listOf("alice", "bob"), ChatIdentity.sortedMemberIds(listOf("bob", "alice", "bob")))
        assertTrue(ChatIdentity.isDirectChat(listOf("alice", "bob"), null))
        assertFalse(ChatIdentity.isDirectChat(listOf("alice", "bob"), "Family"))
        assertFalse(ChatIdentity.isDirectChat(listOf("alice", "bob", "cara"), null))
    }

    @Test
    fun chatTitleResolutionAndSorting() {
        val older = Chat(
            id = "alice_bob",
            memberIds = listOf("alice", "bob"),
            memberPhones = mapOf("alice" to "+15550100100", "bob" to "+15550100101"),
            isGroup = false,
            dmKey = "alice_bob",
            createdBy = "alice",
            createdAtEpochMs = 1L,
            updatedAtEpochMs = 10L,
        )
        val newer = Chat(
            id = "group-1",
            memberIds = listOf("alice", "bob", "cara"),
            isGroup = true,
            title = "Family",
            createdBy = "alice",
            createdAtEpochMs = 2L,
            updatedAtEpochMs = 20L,
        )
        val profiles = mapOf(
            "bob" to PublicProfile("bob", "Bob", "#2E6150", 1L),
        )

        assertEquals("Bob", ChatIdentity.displayTitle(older, "alice", profiles))
        assertEquals("Family", ChatIdentity.displayTitle(newer, "alice", profiles))
        assertEquals(listOf("group-1", "alice_bob"), ChatIdentity.sortedChats(listOf(older, newer)).map { it.id })
        assertEquals("bob", ChatIdentity.otherMemberId(older, "alice"))
    }

    @Test
    fun avatarInitialsAndRelativeTime() {
        assertEquals("KW", AvatarPalette.initials("Kraig Wastlund"))
        assertEquals("M", AvatarPalette.initials("Mom"))
        assertEquals("?", AvatarPalette.initials("  "))
        assertEquals("Just now", RelativeTimestamp.string(1_000L, 1_010L))
        assertEquals("2m", RelativeTimestamp.string(1_000L, 121_000L))
    }
}
