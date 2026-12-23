package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.GifAttachment
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.ThreadStyle
import com.ktw.circumvent.ui.ThreadStyleColors
import com.ktw.circumvent.ui.noteTilt
import com.ktw.circumvent.ui.stickyNoteWidth
import com.ktw.circumvent.ui.theme.DarkColors
import com.ktw.circumvent.ui.theme.LightColors
import com.ktw.circumvent.ui.toRgb
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.StickyNote
import com.ktw.circumvent.util.ThreadGrouping
import java.io.File
import java.time.ZoneId
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ThreadStyleTest {
    private val utc = ZoneId.of("UTC")

    private fun message(
        id: String = "m",
        senderId: String = "kraig",
        type: MessageType = MessageType.TEXT,
        text: String? = "Hi",
        at: Long = 1_000,
        width: Int? = null,
        height: Int? = null,
        path: String? = null,
        gif: GifAttachment? = null,
        isDeleted: Boolean = false,
    ) = Message(
        id = id, chatId = "c1", senderId = senderId, type = type, text = text, mediaPath = path,
        width = width, height = height, gif = gif, createdAtEpochMs = at, isDeleted = isDeleted,
    )

    // The shared style

    private fun chat(style: Any?) = FirestoreMapper.chat(
        "c1",
        mapOf(
            "memberIds" to listOf("alice", "bob"), "createdBy" to "alice",
            "createdAt" to 1_000L, "updatedAt" to 1_000L, "threadStyle" to style,
        ),
    )!!

    @Test
    fun readsTheSharedStyle() {
        assertEquals(
            listOf("bubbles", "leftAligned", "compact", "notes", "stickyNote"),
            ThreadStyle.entries.map { it.wireValue },
        )
        ThreadStyle.entries.forEach { assertEquals(it, chat(it.wireValue).threadStyle) }
    }

    @Test
    fun unknownStylesShowAsBubbles() {
        listOf(null, "", "Bubbles", "hologram", 3).forEach { assertNull(chat(it).threadStyle) }
        assertEquals(ThreadStyle.BUBBLES, ThreadStyle.DEFAULT)
    }

    @Test
    fun theRulesAcceptEveryStyle() {
        val rule = File("../../firebase/firestore.rules").readText()
            .substringAfter("function isValidThreadStyle(value) {").substringBefore("}")
        ThreadStyle.entries.forEach { assertTrue(it.wireValue, "'${it.wireValue}'" in rule) }
    }

    // Sender runs

    @Test
    fun runsStartAtANewSenderAGapOrANewDay() {
        val minute = 60_000L
        val messages = listOf(
            message("m1", at = 0),
            message("m2", at = 5 * minute),
            message("m3", at = 10 * minute + 1),
            message("m4", "brenda", at = 11 * minute),
            message("m5", "brenda", at = 24 * 60 * minute - 1),
            message("m6", "brenda", at = 24 * 60 * minute),
        )
        assertEquals(setOf("m1", "m3", "m4", "m5", "m6"), ThreadGrouping.runStartIds(messages, utc))
        assertEquals(emptySet<String>(), ThreadGrouping.runStartIds(emptyList(), utc))
    }

    @Test
    fun senderChangesIgnoreSystemLines() {
        val added = message("s", "system", MessageType.MEMBER_ADDED)
        assertEquals(
            setOf("m3", "m4"),
            ThreadGrouping.senderChangeIds(
                listOf(message("m1"), message("m2"), message("m3", "brenda"), message("m4")),
            ),
        )
        assertEquals(
            emptySet<String>(),
            ThreadGrouping.senderChangeIds(listOf(message("m1"), added, message("m2", "brenda"))),
        )
        assertTrue("m2" in ThreadGrouping.runStartIds(listOf(message("m1"), added, message("m2")), utc))
        assertFalse(ThreadGrouping.changesSender(null, "kraig"))
    }

    // Sticky notes. The numbers were printed by StickyNote in ThreadStyleViews.swift.

    private class Expected(
        val id: String,
        val hash: ULong,
        val paper: StickyNote.Paper,
        val position: Double,
        val tilt: Double,
        /** Left edge of a 170 × 128 note in a 378 wide thread. */
        val x: Double,
        /** Angle and left edge of a 264 × 700 note, whose corners would stick out too far. */
        val tallAngle: Double,
        val tallX: Double,
    )

    private val fromTheIPhone = listOf(
        Expected(
            "message-1", 0x48c2837a944a4b57uL, StickyNote.Paper.BLUE,
            0.2943007553215839, 3.5274204623483634, 62.76826218993556, 1.6372450777777654, 37.64210133178298,
        ),
        Expected(
            "message-2", 0x0cb789e7ad638171uL, StickyNote.Paper.BLUE,
            0.5056382085908293, -3.8705577172503243, 105.1262176177208, -1.6372450777777654, 57.530599277319546,
        ),
        Expected(
            "x7Kp2QmZr9TfLw4Yb8Nc", 0xf7b15bce0008180auL, StickyNote.Paper.YELLOW,
            0.09390402075226978, 1.5004272526131075, 20.869438541956516, 1.5004272526131075, 18.11166593632434,
        ),
        Expected(
            "A1b2C3d4E5f6G7h8I9j0", 0xa596779975e75f08uL, StickyNote.Paper.ORANGE,
            0.37122148470283056, -3.1119707026779584, 78.07664032985437, -1.6372450777777654, 44.88094018690572,
        ),
        Expected(
            "Zq0", 0xf7ae8cc00ff5384euL, StickyNote.Paper.PINK,
            0.21994354161898222, 1.7181658655680172, 46.801664608205044, 1.6372450777777654, 30.644509238743293,
        ),
        Expected(
            "café-🦧", 0x855aa9c7836f6ef1uL, StickyNote.Paper.BLUE,
            0.4333714808880751, -3.2969710841535056, 90.61300233162504, -1.6372450777777654, 50.72973817478806,
        ),
    )

    @Test
    fun stickyNotesSitWhereTheyDoOnTheIPhone() {
        val small = StickyNote.Size(170.0, 128.0)
        val tall = StickyNote.Size(264.0, 700.0)
        assertEquals(0xf52a15e9a9b5e89buL, StickyNote.stableHash(""))
        fromTheIPhone.forEach {
            val note = StickyNote.of(it.id)
            assertEquals(it.id, it.hash, StickyNote.stableHash(it.id))
            assertEquals(it.id, it.paper, StickyNote.paper(it.id))
            assertEquals(it.id, it.position, note.position, 1e-12)
            assertEquals(it.id, it.tilt, note.tilt, 1e-12)
            assertEquals(it.id, it.x, note.originX(small, 378.0), 1e-9)
            assertEquals(it.id, it.tallAngle, note.angle(tall), 1e-9)
            assertEquals(it.id, it.tallX, note.originX(tall, 378.0), 1e-9)
        }
        val overhang = StickyNote.of("message-1").overhang(tall)
        assertEquals(9.946111449070798, overhang.width, 1e-9)
        assertEquals(3.6285422621465955, overhang.height, 1e-9)
    }

    @Test
    fun stickyNotesVary() {
        val ids = (0 until 500).map { "message-$it" }
        val notes = ids.map(StickyNote::of)
        assertTrue(notes.any { it.position < 0.1 } && notes.any { it.position > 0.9 })
        assertTrue(notes.any { it.tilt < -4 } && notes.any { it.tilt > 4 })
        assertTrue(notes.all { abs(it.tilt) in 1.5..5.0 })
        assertEquals(StickyNote.Paper.entries.toSet(), ids.map(StickyNote::paper).toSet())
    }

    @Test
    fun turnedNotesStayOnScreen() {
        for (container in listOf(296.0, 336.0, 1000.0)) {
            val widest = container - StickyNote.MAX_SIDE_OVERHANG * 2
            val sizes = listOf(170.0 to 128.0, 264.0 to 380.0, widest to 60.0, widest to 4000.0)
            for ((width, height) in sizes) for (id in 0 until 500) {
                val size = StickyNote.Size(width, height)
                val note = StickyNote.of("message-$id")
                val radians = abs(note.angle(size)) * PI / 180
                val turnedWidth = width * cos(radians) + height * sin(radians)
                val center = note.originX(size, container) + width / 2
                assertTrue(center - turnedWidth / 2 >= -0.01)
                assertTrue(center + turnedWidth / 2 <= container + 0.01)
            }
        }
    }

    @Test
    fun stickyNotesAreAsWideAsOnTheIPhone() {
        fun width(message: Message, scale: Float = 1f) = stickyNoteWidth(message, scale)
        assertEquals(170f, width(message(text = "a".repeat(60))))
        assertEquals(210f, width(message(text = "a".repeat(61))))
        assertEquals(210f, width(message(text = "a".repeat(160))))
        assertEquals(260f, width(message(text = "a".repeat(161))))
        assertEquals(340f, width(message(), scale = 2f))
        // Swift counts an emoji as one character.
        assertEquals(170f, width(message(text = "😀".repeat(60))))
        assertEquals(210f, width(message(isDeleted = true)))
        assertEquals(240f, width(message(type = MessageType.AUDIO, path = "a.m4a"), scale = 2f))
        assertEquals(264f, width(message(type = MessageType.IMAGE, path = "a.jpg", width = 400, height = 300)))
        assertEquals(160f, width(message(type = MessageType.IMAGE, path = "a.jpg", width = 100, height = 900)))
        assertEquals(264f, width(message(gif = GifAttachment("https://x/a.gif", 300, 200))))
    }

    @Test
    fun noteTiltComesFromTheId() {
        // "a" is 97, "b" 98 and so on; the iPhone picks by the sum of the characters.
        assertEquals(listOf(0.6f, -0.4f, 0.8f, -0.8f), listOf("a", "b", "c", "d").map(::noteTilt))
        assertEquals(0.8f, noteTilt("ab"))
    }

    // Colors

    @Test
    fun textIsReadableForEverySenderColor() {
        val senders = (0..255 step 51).flatMap { r ->
            (0..255 step 51).flatMap { g -> (0..255 step 51).map { b -> RgbColor(r, g, b) } }
        } + AvatarPalette.colors.map { RgbColor.parse(it)!! }
        mapOf("light" to LightColors, "dark" to DarkColors).forEach { (mode, scheme) ->
            val background = scheme.background.toRgb()
            val text = scheme.onSurface.toRgb()
            senders.forEach { sender ->
                val card = ThreadStyleColors.noteCard(sender, scheme.surfaceContainer.toRgb())
                val what = "$mode ${sender.hex}"
                assertReadable("$what name", sender.readableOn(background), background)
                assertReadable("$what name on card", sender.readableOn(card), card)
                assertReadable("$what text on card", text, card)
                assertReadable("$what caption on card", scheme.onSurfaceVariant.toRgb().readableOn(card), card)
                assertReadable("$what voice", text, ThreadStyleColors.voiceFill(card, background))
                val ownReaction = card.mixedWith(scheme.primary.toRgb(), 0.18)
                assertReadable("$what own reaction", text, ownReaction)
                assertReadable("$what bar", ThreadStyleColors.edge(sender, background), background, 1.5)
                assertReadable("$what edge", ThreadStyleColors.edge(sender, card), card, 1.5)
            }
        }
    }

    @Test
    fun textIsReadableOnEveryPaper() {
        val black = RgbColor(0, 0, 0)
        (StickyNote.Paper.entries.map { it.color } + StickyNote.deletedPaper).forEach { paper ->
            val shade = ThreadStyleColors.paperShade(paper)
            assertReadable("text on ${paper.hex}", black, shade)
            val caption = LightColors.onSurfaceVariant.toRgb().readableOn(shade)
            assertReadable("caption on ${paper.hex}", caption, shade)
            assertReadable("caption on ${paper.hex}, unshaded", caption, paper)
            assertReadable("reaction on ${paper.hex}", black, shade.mixedWith(LightColors.primary.toRgb(), 0.18))
        }
    }

    private fun assertReadable(what: String, text: RgbColor, fill: RgbColor, atLeast: Double = 4.5) {
        val contrast = text.contrastWith(fill)
        assertTrue("$what is %.2f:1".format(contrast), contrast >= atLeast)
    }
}
