package com.ktw.circumvent

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.ui.MessageTextSizes
import com.ktw.circumvent.ui.formattedString
import com.ktw.circumvent.ui.formattedTextColor
import com.ktw.circumvent.ui.stickyNoteWidth
import com.ktw.circumvent.ui.toColor
import com.ktw.circumvent.util.FormatRun
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.LineFormat
import com.ktw.circumvent.util.MessageLinks
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.StickyNote
import com.ktw.circumvent.util.TextFormat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FormattedMessageTest {
    private val white = RgbColor(255, 255, 255)
    private val black = RgbColor(0, 0, 0)

    private fun wire(text: String, runs: String = "", lines: String = "") =
        """{"v":1,"h":"${FormattedText.fingerprint(text)}","r":[$runs],"p":[$lines]}"""

    private fun isPlain(words: FormattedText) =
        words.hasPlainLines && words.formatRuns.all { it.format == TextFormat.plain }

    private fun formatted(words: FormattedText): Map<String, TextFormat> =
        words.formatRuns.filter { it.format != TextFormat.plain }
            .associate { words.text.substring(it.start, it.end) to it.format }

    private fun shown(words: FormattedText, start: Int = 0, end: Int = words.text.length): AnnotatedString =
        formattedString(
            words, MessageLinks.find(words.text), Color.Black, white, MessageTextSizes.BODY, start, end,
        ) {}

    /** All styles on one character, combined as they are drawn. */
    private fun AnnotatedString.styleAt(index: Int): SpanStyle =
        spanStyles.filter { index in it.start until it.end }.fold(SpanStyle()) { style, span -> style.merge(span.item) }

    /** The two `formatting` strings below were printed by the iPhone app's own RichText.swift. */
    @Test
    fun readsEveryKindOfFormattingFromTheIPhone() {
        val words = FormattedText.of(
            "Hé 🎉 list\none\ntwo\nend",
            """{"h":"e21a5ffd42d9a833","p":[{"l":"number","n":2,"s":1},{"a":"right","n":1,"s":3}],"r":[{"b":true,"c":"#12AB34","h":"green","i":true,"n":5,"s":0,"u":true,"x":true,"z":"large"},{"n":4,"s":6,"z":"small"}],"v":1}""",
        )
        assertEquals(
            mapOf(
                "Hé 🎉" to TextFormat(
                    bold = true,
                    italic = true,
                    underline = true,
                    strikethrough = true,
                    highlight = TextFormat.Highlight.GREEN,
                    color = RgbColor(0x12, 0xAB, 0x34),
                    size = TextFormat.Size.LARGE,
                ),
                "list" to TextFormat(size = TextFormat.Size.SMALL),
            ),
            formatted(words),
        )
        assertEquals(listOf(null, "1.", "2.", null), words.formattedLines.map { it.marker })
        assertEquals(LineFormat.Alignment.RIGHT, words.formattedLines.last().format.alignment)
        assertEquals(
            listOf("Hé 🎉 list", "one", "two", "end"),
            words.formattedLines.map { words.text.substring(it.start, it.end) },
        )
    }

    @Test
    fun emojiFromTheIPhoneKeepTheFormattingOnTheRightWords() {
        val words = FormattedText.of(
            "👨‍👩‍👧 Dinner 🍕 at 6!\n• milk 🥛\n\nBring 🎂",
            """{"h":"a6b2180865ee9f0b","p":[{"a":"center","l":"bullet","n":1,"s":1}],"r":[{"b":true,"h":"yellow","n":7,"s":16},{"c":"#D02020","n":2,"s":42}],"v":1}""",
        )
        assertEquals(
            mapOf(
                "🍕 at 6" to TextFormat(bold = true, highlight = TextFormat.Highlight.YELLOW),
                "🎂" to TextFormat(color = RgbColor(0xD0, 0x20, 0x20)),
            ),
            formatted(words),
        )
        val bullets = LineFormat(LineFormat.ListKind.BULLET, LineFormat.Alignment.CENTER)
        assertEquals(listOf(LineFormat.plain, bullets, LineFormat.plain, LineFormat.plain), words.formattedLines.map { it.format })
    }

    @Test
    fun emojiAreNeverSplit() {
        val words = FormattedText.of("a🎉b", wire("a🎉b", """{"s":2,"n":2,"b":true}"""))
        assertEquals(listOf(FormatRun(0, 3, TextFormat.plain), FormatRun(3, 4, TextFormat(bold = true))), words.formatRuns)
    }

    @Test
    fun numbersStartOverAfterAnotherKindOfLine() {
        val text = "a\nb\nc\nd"
        val words = FormattedText.of(
            text, wire(text, lines = """{"s":0,"n":2,"l":"number"},{"s":2,"n":1,"l":"bullet"},{"s":3,"n":1,"l":"number"}"""),
        )
        assertEquals(listOf("1.", "2.", "•", "1."), words.formattedLines.map { it.marker })
    }

    @Test
    fun damagedFormattingShowsThePlainWords() {
        val bold = """{"s":0,"n":2,"b":true}"""
        val good = wire("Hi", bold)
        assertFalse(isPlain(FormattedText.of("Hi", good)))
        listOf(
            null,
            "",
            "not json",
            "[]",
            good.dropLast(3),
            good.replace("\"v\":1", "\"v\":2"),
            good.replace("\"v\":1", "\"v\":\"1\""),
            good.replace(",\"p\":[]", ""),
            good.replace("\"p\":[]", "\"p\":5"),
            good.replace("true", "\"yes\""),
            wire("Hi", "$bold,5"),
            wire("Hi", """{"s":0,"n":2,"b":true,"c":7}"""),
            wire("Hi", """{"n":2,"b":true}"""),
            // Other words: an old app version changed only the text.
            wire("Ho", bold),
            // More than the rules allow.
            good + " ".repeat(20_000),
        ).forEach { assertTrue("$it", isPlain(FormattedText.of("Hi", it))) }
    }

    @Test
    fun unknownFormattingIsSkipped() {
        val runs = """{"s":0,"n":1,"c":"red","h":"plaid","z":"huge","q":1},{"s":-1,"n":2,"b":true},{"s":1,"n":${Int.MAX_VALUE},"b":true}"""
        val lines = """{"s":0,"n":2,"l":"bullet"},{"s":0,"n":1,"l":"stars","a":"up"}"""
        assertTrue(isPlain(FormattedText.of("Hi", wire("Hi", runs, lines))))
        val partly = FormattedText.of("Hi", wire("Hi", """{"s":0,"n":2,"b":true,"h":"plaid","c":null}"""))
        assertEquals(mapOf("Hi" to TextFormat(bold = true)), formatted(partly))
    }

    @Test
    fun bubbleShowsFormattingAndTheRestUsesThePlainWords() {
        val text = " Hi you\n"
        val data = mapOf(
            "senderId" to "alice", "type" to "text", "text" to text, "createdAt" to 1L,
            "formatting" to wire(text, """{"s":4,"n":3,"b":true}""", """{"s":0,"n":1,"l":"bullet"}"""),
        )
        val message = FirestoreMapper.message("m1", "c1", data)!!
        val words = MessageHelpers.formattedText(message)
        assertEquals("Hi you", words.text)
        assertEquals(setOf("you"), formatted(words).keys)
        assertEquals("•", words.formattedLines.single().marker)
        assertEquals("Hi you", MessageHelpers.copyableText(message))
        assertEquals("Hi you", MessageHelpers.previewText(message))

        val deleted = FirestoreMapper.message("m1", "c1", data + ("deleted" to true))!!
        assertTrue(isPlain(MessageHelpers.formattedText(deleted)))
        assertEquals("Photo", MessageHelpers.formattedText(message.copy(type = MessageType.IMAGE)).text)
    }

    @Test
    fun formattingIsDrawn() {
        val words = FormattedText.of(
            "all none",
            wire("all none", """{"s":0,"n":3,"b":true,"i":true,"u":true,"x":true,"h":"pink","z":"large"}"""),
        )
        val shown = shown(words)
        assertEquals("all none", shown.text)
        val style = shown.styleAt(0)
        assertEquals(FontWeight.Bold, style.fontWeight)
        assertEquals(FontStyle.Italic, style.fontStyle)
        assertEquals(TextDecoration.combine(listOf(TextDecoration.Underline, TextDecoration.LineThrough)), style.textDecoration)
        assertEquals(TextFormat.Highlight.PINK.color.toColor(), style.background)
        assertEquals(MessageTextSizes.BODY.large, style.fontSize)
        assertEquals(Color.Black, style.color)
        assertEquals(SpanStyle(), shown.styleAt(4))
        assertTrue(shown(FormattedText.of("Hello", null)).spanStyles.isEmpty())
    }

    @Test
    fun linksAreUnderlinedInTheTextColor() {
        val words = FormattedText.of("go to example.com now", null)
        val shown = shown(words)
        val link = shown.getLinkAnnotations(0, shown.length).single()
        assertEquals("example.com", shown.text.substring(link.start, link.end))
        assertEquals("http://example.com", (link.item as LinkAnnotation.Url).url)
        assertEquals(SpanStyle(color = Color.Black, textDecoration = TextDecoration.Underline), shown.styleAt(link.start))
        assertEquals(SpanStyle(), shown.styleAt(link.end))
    }

    @Test
    fun linksKeepTheirFormattingAndWorkInListLines() {
        val text = "see\nexample.com now"
        val words = FormattedText.of(
            text, wire(text, """{"s":4,"n":7,"b":true,"x":true,"c":"#D02020"}""", """{"s":1,"n":1,"l":"bullet"}"""),
        )
        val line = words.formattedLines[1]
        val shown = shown(words, line.start, line.end)
        assertEquals("example.com now", shown.text)
        val link = shown.getLinkAnnotations(0, shown.length).single()
        assertEquals(0 to 11, link.start to link.end)
        val style = shown.styleAt(0)
        assertEquals(FontWeight.Bold, style.fontWeight)
        assertEquals(Color(0xD0, 0x20, 0x20), style.color)
        assertEquals(TextDecoration.combine(listOf(TextDecoration.Underline, TextDecoration.LineThrough)), style.textDecoration)
        // The link goes on after the bold part.
        assertNull(shown.styleAt(8).fontWeight)
        assertEquals(TextDecoration.Underline, shown.styleAt(8).textDecoration)
        assertTrue(shown(words, 0, 3).getLinkAnnotations(0, 3).isEmpty())
    }

    @Test
    fun pickedColorsStayVisibleOnEveryBackground() {
        val steps = listOf(0, 51, 102, 153, 204, 255)
        val colors = steps.flatMap { r -> steps.flatMap { g -> steps.map { b -> RgbColor(r, g, b) } } }
        for (background in colors) {
            for (picked in colors) {
                val color = formattedTextColor(TextFormat(color = picked), background)!!
                assertTrue("$picked on $background", color.contrastWith(background) >= 2.0)
            }
        }
        val red = RgbColor(0xD0, 0x20, 0x20)
        assertEquals(red, formattedTextColor(TextFormat(color = red), white))
        assertNull(formattedTextColor(TextFormat(bold = true), black))
    }

    @Test
    fun highlightedTextIsReadableInDarkModeToo() {
        TextFormat.Highlight.entries.forEach { highlight ->
            val text = formattedTextColor(TextFormat(highlight = highlight), black)!!
            assertTrue("$highlight", text.contrastWith(highlight.color) >= 4.5)
            // A picked color has to show on the highlight, not on the bubble.
            val yellow = formattedTextColor(TextFormat(highlight = highlight, color = RgbColor(255, 235, 89)), black)!!
            assertTrue("$highlight", yellow.contrastWith(highlight.color) >= 2.0)
        }
    }

    @Test
    fun stickyNotesWithLargeTextAreWiderAsOnTheIPhone() {
        val text = "a".repeat(40)
        val message = Message("m1", "c1", "alice", MessageType.TEXT, text, createdAtEpochMs = 1L)
        assertEquals(170f, stickyNoteWidth(message, 1f))
        assertEquals(210f, stickyNoteWidth(message.copy(formatting = wire(text, """{"s":0,"n":1,"z":"large"}""")), 1f))
        assertEquals(260, StickyNote.textWidth("a".repeat(81), hasLargeText = true))
    }
}
