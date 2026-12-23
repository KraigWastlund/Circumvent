package com.ktw.circumvent.ui

import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import com.ktw.circumvent.util.DictationEcho

/** The text in the message box. Keeps the box empty when voice typing adds words after Send. */
class ComposerDraft(private val nowMs: () -> Long = { System.nanoTime() / 1_000_000 }) {
    val fieldState = TextFieldState()
    val text: String get() = fieldState.text.toString()

    private val echo = DictationEcho()

    /** Whole words were added at once, as voice typing does (so do swipe typing and suggestions). */
    private var hasWordInserts = false
    private var isPasting = false

    /** Sees every change the user or the keyboard makes, before it shows. */
    val inputFilter = InputTransformation {
        val old = originalText.toString()
        val new = asCharSequence().toString()
        if (new == old) return@InputTransformation
        val wasPasted = isPasting
        isPasting = false
        when {
            !wasPasted && echo.shouldClear(new, nowMs()) -> {
                replace(0, length, "")
                hasWordInserts = false
            }
            new.isEmpty() -> hasWordInserts = false
            !wasPasted && DictationEcho.insertedText(old, new).let { it.codePointCount(0, it.length) } > 1 ->
                hasWordInserts = true
        }
    }

    /** The next change is a paste, which is always meant, even right after sending the same text. */
    fun willPaste() {
        isPasting = true
        echo.reset()
    }

    /** Returns the text and leaves the box empty. */
    fun take(): String {
        val taken = text
        fieldState.clearText()
        echo.messageSent(taken, mayBeDictated = hasWordInserts, nowMs())
        hasWordInserts = false
        isPasting = false
        return taken
    }

    /** Puts back a message that couldn't be sent, before anything written since. */
    fun putBack(unsent: String) {
        echo.reset()
        val since = text
        fieldState.setTextAndPlaceCursorAtEnd(if (since.isBlank()) unsent else "$unsent\n$since")
    }
}
