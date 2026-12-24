package com.ktw.circumvent

import com.ktw.circumvent.ui.FormattedTextEditor
import com.ktw.circumvent.util.FormatChange
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.LineFormat
import com.ktw.circumvent.util.LineFormat.Alignment
import com.ktw.circumvent.util.LineFormat.ListKind
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.TextFormat
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FormattedTextEditorTest {
    private fun editor(text: String = "") = FormattedTextEditor(FormattedText.plain(text))

    private fun FormattedTextEditor.type(words: String) = words.forEach { onReplaced(selectionStart, 0, it.toString()) }

    private fun FormattedTextEditor.backspace() = onReplaced(selectionStart - 1, 1, "")

    private fun FormattedTextEditor.bold() =
        text.formatRuns.filter { it.format.bold }.map { text.text.substring(it.start, it.end) }

    private fun FormattedTextEditor.markers() = text.formattedLines.map { it.marker }

    private fun fields(json: JSONObject, key: String): Map<String, Any> =
        json.getJSONArray(key).getJSONObject(0).let { run -> run.keys().asSequence().associateWith { run.get(it) } }

    @Test
    fun formatsTheSelection() {
        val editor = editor("Hello there")
        editor.select(0, 5)
        editor.toggleBold()
        editor.format(FormatChange.color(RgbColor(0xD0, 0x20, 0x20)))
        editor.format(FormatChange.highlight(TextFormat.Highlight.PINK))
        editor.format(FormatChange.size(TextFormat.Size.LARGE))
        val expected = TextFormat(
            bold = true, highlight = TextFormat.Highlight.PINK, color = RgbColor(0xD0, 0x20, 0x20), size = TextFormat.Size.LARGE,
        )
        assertEquals(expected, editor.currentFormat)
        assertEquals(listOf(expected, TextFormat.plain), editor.text.formatRuns.map { it.format })
        // Partly bold: the button is off, and makes all of it bold.
        editor.select(0, 11)
        assertFalse(editor.currentFormat.bold)
        editor.toggleBold()
        assertEquals("Hello there", editor.bold().joinToString(""))
        editor.toggleBold()
        assertTrue(editor.bold().isEmpty())
    }

    /** What the iPhone reads, in RichText.swift's own names. */
    @Test
    fun savesTheSameFormAsTheIPhone() {
        val editor = editor("a\nb")
        editor.select(0, 3)
        editor.toggleItalic()
        editor.toggleUnderline()
        editor.toggleStrikethrough()
        editor.format(FormatChange.highlight(TextFormat.Highlight.ORANGE))
        editor.format(FormatChange.color(RgbColor(1, 2, 255)))
        editor.format(FormatChange.size(TextFormat.Size.SMALL))
        editor.toggleList(ListKind.NUMBER)
        editor.align(Alignment.CENTER)
        val json = JSONObject(editor.text.toWire()!!)
        val run = mapOf(
            "s" to 0, "n" to 3, "i" to true, "u" to true, "x" to true, "h" to "orange", "c" to "#0102FF", "z" to "small",
        )
        assertEquals(run, fields(json, "r"))
        assertEquals(mapOf("s" to 0, "n" to 2, "l" to "number", "a" to "center"), fields(json, "p"))
        assertTrue(FormattedText.of("a\nb", json.toString()).looksLike(editor.text))
    }

    @Test
    fun typesWithTheStyleThatIsOn() {
        val editor = editor("Hi ")
        editor.toggleBold()
        // Keyboards replace the whole word for each letter.
        editor.onReplaced(3, 0, "y")
        editor.onReplaced(3, 1, "yo")
        editor.onReplaced(3, 2, "you")
        editor.toggleBold()
        editor.onReplaced(3, 3, "you!")
        assertEquals(listOf("you"), editor.bold())
        // The same letter again: only the position tells which one is new.
        val same = editor("aaa")
        same.select(1, 1)
        same.toggleBold()
        same.type("a")
        assertEquals(1, same.text.formatRuns.first { it.format.bold }.start)
    }

    @Test
    fun movingTheCursorContinuesTheStyleThere() {
        val editor = editor("one two")
        editor.select(0, 3)
        editor.toggleBold()
        editor.select(3, 3)
        editor.type("s")
        assertEquals(listOf("ones"), editor.bold())
        editor.select(8, 8)
        editor.type("s")
        assertEquals(listOf("ones"), editor.bold())
    }

    @Test
    fun listsContinueAndEnd() {
        val editor = editor()
        editor.toggleList(ListKind.NUMBER)
        editor.type("one\n")
        assertEquals(listOf("1.", "2."), editor.markers())
        assertFalse(editor.endList(0, onlyIfEmpty = true))
        // Return on the empty second item.
        assertTrue(editor.endList(4, onlyIfEmpty = true))
        assertEquals(listOf("1.", null), editor.markers())
        assertEquals("one\n", editor.text.text)
        // Delete at the start of an item, but not inside it.
        assertFalse(editor.endList(1, onlyIfEmpty = false))
        assertTrue(editor.endList(0, onlyIfEmpty = false))
        assertEquals(listOf<String?>(null, null), editor.markers())
        assertFalse(editor.endList(0, onlyIfEmpty = false))
    }

    @Test
    fun listsAndAlignmentChangeEveryTouchedLine() {
        val editor = editor("a\nb\nc")
        // Ends right after a line break, so "c" isn't touched.
        editor.select(0, 4)
        editor.toggleList(ListKind.BULLET)
        assertEquals(listOf("•", "•", null), editor.markers())
        editor.select(0, 5)
        assertEquals(ListKind.NONE, editor.currentLineFormat.list)
        editor.align(Alignment.RIGHT)
        assertEquals(LineFormat(ListKind.NONE, Alignment.RIGHT), editor.currentLineFormat)
        editor.toggleList(ListKind.BULLET)
        editor.toggleList(ListKind.BULLET)
        assertEquals(listOf<String?>(null, null, null), editor.markers())
    }

    @Test
    fun undoGoesBackAWordAtATime() {
        val editor = editor()
        assertFalse(editor.canUndo)
        editor.type("one two")
        editor.undo()
        assertEquals("one ", editor.text.text)
        editor.redo()
        assertEquals("one two", editor.text.text)
        editor.undo()
        editor.undo()
        assertEquals("", editor.text.text)
        assertFalse(editor.canUndo)
        editor.type("x")
        assertFalse(editor.canRedo)
    }

    @Test
    fun undoBringsBackFormattingAndDeletedWords() {
        val editor = editor("Hello")
        var shown = 0
        editor.onChanged = { shown++ }
        editor.select(0, 5)
        editor.toggleBold()
        editor.select(5, 5)
        repeat(5) { editor.backspace() }
        assertEquals("", editor.text.text)
        editor.undo()
        assertEquals(listOf("Hello"), editor.bold())
        editor.undo()
        assertTrue(editor.text.isPlain)
        assertEquals(0 to 5, editor.selectionStart to editor.selectionEnd)
        editor.redo()
        assertEquals(listOf("Hello"), editor.bold())
        assertEquals(4, shown)
    }

    @Test
    fun autocorrectIsItsOwnUndoStep() {
        val editor = editor()
        editor.type("teh")
        editor.onReplaced(0, 3, "the")
        editor.undo()
        assertEquals("teh", editor.text.text)
    }

    @Test
    fun pickingTheFormatItHasIsNoUndoStep() {
        val editor = editor("Hi")
        editor.select(0, 2)
        editor.align(Alignment.LEFT)
        editor.format(FormatChange.highlight(null))
        assertFalse(editor.canUndo)
    }
}
