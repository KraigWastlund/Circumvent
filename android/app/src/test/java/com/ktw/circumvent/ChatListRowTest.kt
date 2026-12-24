package com.ktw.circumvent

import androidx.compose.ui.graphics.toArgb
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.ui.theme.DarkColors
import com.ktw.circumvent.ui.theme.LightColors
import com.ktw.circumvent.util.ChatListRowLogic
import com.ktw.circumvent.util.ChatListRowLogic.Cluster
import com.ktw.circumvent.util.RgbColor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatListRowTest {
    private fun group(
        vararg memberIds: String,
        createdBy: String = "me",
        text: String? = "Hi",
        sender: String? = null,
        isGroup: Boolean = true,
    ) = Chat(
        id = "g",
        memberIds = memberIds.toList(),
        isGroup = isGroup,
        title = "❤️ Family ❤️",
        createdBy = createdBy,
        createdAtEpochMs = 1L,
        updatedAtEpochMs = 1L,
        lastMessageText = text,
        lastMessageSenderId = sender,
    )

    private fun label(chat: Chat, vararg names: Pair<String, String>) =
        ChatListRowLogic.senderLabel(chat, "me", mapOf(*names)::get)

    private fun description(chat: Chat, vararg names: Pair<String, String>) =
        ChatListRowLogic.clusterDescription(chat, "me", mapOf(*names)::get)

    @Test
    fun clusterShowsOtherMembersCreatorFirst() {
        assertEquals(
            Cluster(listOf("z", "a"), 0),
            ChatListRowLogic.cluster(group("a", "me", "z", "a", createdBy = "z"), "me"),
        )
    }

    @Test
    fun clusterNeverExceedsFourCircles() {
        assertEquals(
            Cluster(listOf("a", "b", "c", "d"), 0),
            ChatListRowLogic.cluster(group("a", "b", "c", "d", "me"), "me"),
        )
        assertEquals(
            Cluster(listOf("a", "b", "c"), 2),
            ChatListRowLogic.cluster(group("a", "b", "c", "d", "e", "me"), "me"),
        )
    }

    @Test
    fun someoneAloneInAGroupSeesThemselves() {
        assertEquals(Cluster(listOf("me"), 0), ChatListRowLogic.cluster(group("me"), "me"))
    }

    @Test
    fun senderIsAFirstNameUnlessShared() {
        val chat = group("a", "b", "me", text = "Photo", sender = "a")
        assertEquals("Brenda", label(chat, "a" to " Brenda Smith", "b" to "Logan"))
        assertEquals("Brenda Smith", label(chat, "a" to "Brenda Smith", "b" to "brenda Jones"))
        // "You" is never confused with someone else.
        assertEquals("Brenda", label(chat, "a" to "Brenda Smith", "me" to "Brenda Jones"))
        assertEquals("Deleted account", label(chat, "a" to "Deleted account"))
    }

    @Test
    fun senderIsYouOrLeftOutWhenUnknown() {
        assertEquals("You", label(group("a", "me", sender = "me")))
        assertNull(label(group("a", "me", sender = "a"), "a" to " "))
        assertNull(label(group("a", "me", sender = "gone")))
    }

    @Test
    fun noSenderForDirectEmptyOrDeleted() {
        listOf(
            group("a", "me", sender = "a", isGroup = false),
            group("a", "me", sender = "a", text = null),
            group("a", "me", sender = "a", text = "Message deleted"),
            group("a", "me", sender = "a", text = "Message deleted by Brenda"),
        ).forEach { assertNull(label(it, "a" to "Brenda")) }
    }

    @Test
    fun descriptionNamesThePeople() {
        val names = arrayOf("a" to "Ann", "b" to "Bob", "c" to "Cy", "d" to "Di", "e" to "Ed")
        assertEquals("Group with Ann, Bob", description(group("a", "b", "me"), *names))
        assertEquals("Group with Ann, Bob & Cy", description(group("a", "b", "c", "me"), *names))
        assertEquals("Group with Ann, Bob, Cy & Di", description(group("a", "b", "c", "d", "me"), *names))
        assertEquals("Group with Ann, Bob, Cy & 2 others", description(group("a", "b", "c", "d", "e", "me"), *names))
        assertEquals("Group with Ann & 1 other", description(group("a", "b", "me"), "a" to "Ann"))
        assertEquals("Group chat", description(group("a", "b", "me")))
    }

    @Test
    fun senderColorsAreReadableInLightAndDark() {
        for (scheme in listOf(LightColors, DarkColors)) {
            val argb = scheme.background.toArgb()
            val background = RgbColor((argb shr 16) and 0xFF, (argb shr 8) and 0xFF, argb and 0xFF)
            for (hex in AvatarPalette.colors + listOf("#000000", "#FFFFFF", "#FFFF00", "#808080")) {
                val text = RgbColor.parse(hex)!!.readableOn(background)
                assertTrue("$hex on ${background.hex}", text.contrastWith(background) >= 4.5)
            }
        }
        val white = RgbColor(255, 255, 255)
        val teal = RgbColor.parse("#2E6150")!!
        assertEquals("Already readable colors are kept", teal, teal.readableOn(white))
    }
}
