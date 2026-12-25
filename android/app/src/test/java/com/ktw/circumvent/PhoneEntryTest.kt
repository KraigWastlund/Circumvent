package com.ktw.circumvent

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import com.ktw.circumvent.util.PhoneEntry
import com.ktw.circumvent.util.PhoneNumberNormalizer
import com.ktw.circumvent.util.PhoneVisualTransformation
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The phone number box on sign-in and in New Chat. "|" is the cursor, as shown on screen. */
class PhoneEntryTest {
    private var box = TextFieldValue()

    /** What is on screen, with the cursor. */
    private val screen: String
        get() {
            val shown = PhoneVisualTransformation.filter(AnnotatedString(box.text))
            val cursor = shown.offsetMapping.originalToTransformed(box.selection.end)
            return shown.text.text.replaceRange(cursor, cursor, "|")
        }

    /** Types or pastes [text] over the selection. */
    private fun enter(text: String) {
        val cursor = box.selection.min + text.length
        val new = box.text.replaceRange(box.selection.min, box.selection.max, text)
        box = PhoneEntry.edited(box, TextFieldValue(new, TextRange(cursor)))
    }

    private fun backspace() {
        val end = box.selection.end
        if (end == 0) return
        box = PhoneEntry.edited(box, TextFieldValue(box.text.removeRange(end - 1, end), TextRange(end - 1)))
    }

    /** Taps the shown text at [offset]. */
    private fun tap(offset: Int) {
        val mapping = PhoneVisualTransformation.filter(AnnotatedString(box.text)).offsetMapping
        box = box.copy(selection = TextRange(mapping.transformedToOriginal(offset)))
    }

    @Test
    fun typingTenDigitsKeepsTheCursorAtTheEnd() {
        val steps = "4357217377".map { enter(it.toString()); screen }
        assertEquals(
            listOf(
                "4|", "43|", "435|", "(435) 7|", "(435) 72|", "(435) 721|",
                "(435) 721-7|", "(435) 721-73|", "(435) 721-737|", "(435) 721-7377|",
            ),
            steps,
        )
        assertEquals("+14357217377", PhoneNumberNormalizer.normalize(box.text))
    }

    @Test
    fun backspacingGoesThroughThePunctuation() {
        enter("4357217377")
        val steps = List(10) { backspace(); screen }
        assertEquals(
            listOf(
                "(435) 721-737|", "(435) 721-73|", "(435) 721-7|", "(435) 721|",
                "(435) 72|", "(435) 7|", "435|", "43|", "4|", "|",
            ),
            steps,
        )
    }

    @Test
    fun editingInTheMiddleStaysInTheMiddle() {
        enter("435721737")
        tap(8)
        assertEquals("(435) 72|1-737", screen)
        enter("9")
        assertEquals("(435) 729|-1737", screen)
        backspace()
        assertEquals("(435) 72|1-737", screen)
        backspace()
        backspace()
        assertEquals("(435|) 173-7", screen)
        backspace()
        assertEquals("(43|1) 737", screen)
        backspace()
        backspace()
        assertEquals("|1 737", screen)
    }

    @Test
    fun tapsOnPunctuationLandAfterTheDigitBeforeIt() {
        enter("4357217377")
        for (offset in 4..6) {
            tap(offset)
            assertEquals("(435|) 721-7377", screen)
        }
        tap(1)
        assertEquals("|(435) 721-7377", screen)
        tap(10)
        assertEquals("(435) 721|-7377", screen)
    }

    @Test
    fun pastingKeepsOnlyTheNumber() {
        enter("(435) 721-7377")
        assertEquals("(435) 721-7377|", screen)

        box = TextFieldValue()
        enter("+1 435-721-7377")
        assertEquals("+1 (435) 721-7377|", screen)
        assertEquals("+14357217377", PhoneNumberNormalizer.normalize(box.text))

        box = TextFieldValue()
        enter("1 (435) 721-7377")
        assertEquals("1 (435) 721-7377|", screen)
        assertEquals("+14357217377", PhoneNumberNormalizer.normalize(box.text))

        box = TextFieldValue("4377", TextRange(2))
        enter("5) 721-73")
        assertEquals("(435) 721-73|77", screen)

        box = TextFieldValue("4357217377", TextRange(0, 10))
        enter("+44 7700 900123")
        assertEquals("+447700900123|", screen)
    }

    @Test
    fun internationalNumbers() {
        "+447700900123".forEach {
            enter(it.toString())
            assertEquals("${box.text}|", screen)
        }
        tap(5)
        enter("9")
        assertEquals("+44779|00900123", screen)
        backspace()
        assertEquals("+4477|00900123", screen)

        // A "+" added in front, and taken away again without losing digits.
        box = TextFieldValue("447700900123".take(10), TextRange(0))
        enter("+")
        assertEquals("+|4477009001", screen)
        box = TextFieldValue("+447700900123", TextRange(1))
        backspace()
        assertEquals("447700900123", box.text)
    }

    @Test
    fun aFullNumberIgnoresMoreDigits() {
        enter("4357217377")
        enter("5")
        assertEquals("(435) 721-7377|", screen)
        tap(3)
        enter("5")
        assertEquals("(43|5) 721-7377", screen)
    }

    @Test
    fun otherCharactersChangeNothing() {
        enter("435")
        listOf("-", " ", "(", "+", "#").forEach {
            enter(it)
            assertEquals("435|", screen)
        }
    }

    @Test
    fun offsetsAreInRangeAndMatchBothWays() {
        val numbers = listOf("4357217377", "14357217377", "+14357217377", "+447700900123", "435721737799")
        for (text in numbers.flatMap { number -> (0..number.length).map { number.take(it) } }) {
            val shown = PhoneVisualTransformation.filter(AnnotatedString(text))
            val mapping = shown.offsetMapping
            val places = (0..text.length).map { mapping.originalToTransformed(it) }
            assertEquals(places.sorted(), places)
            assertEquals(shown.text.length, places.last())
            for (offset in 0..text.length) assertEquals(offset, mapping.transformedToOriginal(places[offset]))
            val back = (0..shown.text.length).map { mapping.transformedToOriginal(it) }
            assertEquals(back.sorted(), back)
            assertTrue(back.all { it in 0..text.length })
        }
    }
}
