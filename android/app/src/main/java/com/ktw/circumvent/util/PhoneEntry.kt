package com.ktw.circumvent.util

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation

/**
 * What a phone number box holds: only digits, after an optional "+". The spaces, brackets and dash are
 * drawn by [PhoneVisualTransformation] and are never part of the text, so they can't move the cursor.
 */
object PhoneEntry {
    private const val US_DIGITS = 10
    private const val MAX_INTERNATIONAL_DIGITS = 15

    /** The box after an edit from [old] to [new], which may have pasted punctuation in it. */
    fun edited(old: TextFieldValue, new: TextFieldValue): TextFieldValue {
        val text = clean(new.text)
        val limit = maxLength(text)
        if (text.length > limit && text.length > old.text.length) {
            // Full: ignore the new digits, instead of pushing out the ones at the end.
            if (old.text.length >= maxLength(old.text)) return old
            return TextFieldValue(text.take(limit), new.selection.cleanedIn(new.text, limit))
        }
        if (text == new.text) return new
        return TextFieldValue(text, new.selection.cleanedIn(new.text, text.length))
    }

    /** Digits, and a "+" only in front of them. */
    private fun clean(raw: String): String = buildString {
        for (char in raw) {
            val digit = Character.digit(char, 10)
            if (digit >= 0) append('0' + digit) else if (char == '+' && length == 0) append(char)
        }
    }

    /** The same places in the cleaned text: after the characters that were kept before them. */
    private fun TextRange.cleanedIn(raw: String, limit: Int) = TextRange(
        clean(raw.take(start)).length.coerceAtMost(limit),
        clean(raw.take(end)).length.coerceAtMost(limit),
    )

    private fun maxLength(text: String): Int = when {
        text.startsWith("+1") -> US_DIGITS + 2
        text.startsWith("+") -> MAX_INTERNATIONAL_DIGITS + 1
        text.startsWith("1") -> US_DIGITS + 1
        else -> US_DIGITS
    }

    /** [text] as shown: "(435) 721-7377", "+1 (435) 721-7377", or as it is for other countries. */
    fun display(text: String): String {
        val prefix = when {
            text.startsWith("+1") -> "+1"
            text.startsWith("+") -> return text
            text.startsWith("1") -> "1"
            else -> ""
        }
        val number = text.drop(prefix.length)
        val shown = when (number.length) {
            in 0..3 -> number
            in 4..6 -> "(${number.take(3)}) ${number.drop(3)}"
            in 7..US_DIGITS -> "(${number.take(3)}) ${number.substring(3, 6)}-${number.drop(6)}"
            else -> number
        }
        return if (prefix.isEmpty() || shown.isEmpty()) prefix + shown else "$prefix $shown"
    }
}

/** Shows the text of a [PhoneEntry] box with its punctuation. */
object PhoneVisualTransformation : VisualTransformation {
    override fun filter(text: AnnotatedString): TransformedText {
        val display = PhoneEntry.display(text.text)
        return TransformedText(AnnotatedString(display), PhoneOffsetMapping(display))
    }
}

/** Keeps the cursor right after the digit it follows, before any punctuation. */
class PhoneOffsetMapping(display: String) : OffsetMapping {
    /** Where each typed character is in the shown text. */
    private val places = display.indices.filter { display[it].isDigit() || display[it] == '+' }

    override fun originalToTransformed(offset: Int): Int = if (offset <= 0) 0 else places[offset - 1] + 1

    override fun transformedToOriginal(offset: Int): Int = places.count { it < offset }
}
