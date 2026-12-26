package com.ktw.circumvent.ui

import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.OutputTransformation
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.util.DictationEcho
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.MentionCandidate
import com.ktw.circumvent.util.MentionHelp
import com.ktw.circumvent.util.MessageMentions

/** The text in the message box. Keeps the box empty when voice typing adds words after Send. */
class ComposerDraft(private val nowMs: () -> Long = { System.nanoTime() / 1_000_000 }) {
    val fieldState = TextFieldState()
    val text: String get() = fieldState.text.toString()

    /** The draft with the formatting it got in the formatting editor; the box itself shows only the words. */
    val formatted: FormattedText get() = withFormatting(text)
    val hasFormatting: Boolean get() = !formatted.isPlain

    /** Null when nothing is formatted. Follows the words with every change by the keyboard. */
    private var formatting by mutableStateOf<FormattedText?>(null)

    /** Chosen in the formatting editor; goes with the message when it is sent. */
    var effect by mutableStateOf<MessageEffect?>(null)
        private set

    /** Who can be mentioned; nobody outside a group. */
    var mentionPeople by mutableStateOf(emptyList<MentionCandidate>())

    /** People whose name in the draft is just a word, unless it has an @. The formatting editor uses it too. */
    var plainNames by mutableStateOf(emptySet<String>())

    /** For the row above the box. */
    val mentionHelp: MentionHelp? by derivedStateOf {
        fieldState.selection.takeIf { it.collapsed }
            ?.let { MessageMentions.help(text, it.end, mentionPeople, plainNames) }
    }

    /** uid -> name as written, for the message as it would be sent now. */
    fun mentionsIn(message: String): Map<String, String> =
        MessageMentions.mentioned(message, mentionPeople, plainNames)

    /** Makes the names of mentioned people stand out in the box. */
    fun mentionHighlight(style: SpanStyle) = OutputTransformation {
        val words = asCharSequence().toString()
        MessageMentions.ranges(words, mentionsIn(words).values).forEach { addStyle(style, it.first, it.last + 1) }
    }

    /** Puts the whole name in place of what was typed of it. */
    fun insertMention(help: MentionHelp, person: MentionCandidate) {
        val words = text
        if (help.end > words.length) return
        val name = help.replacement(words, person)
        fieldState.edit {
            replace(help.start, help.end, name)
            selection = TextRange(help.start + name.length)
        }
        if (formatting != null) formatting = withFormatting(text).takeUnless { it.isPlain }
    }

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
        if (asCharSequence().isBlank()) {
            effect = null
            plainNames = emptySet()
        }
        if (formatting != null) formatting = withFormatting(asCharSequence().toString()).takeUnless { it.isPlain }
    }

    /** The next change is a paste, which is always meant, even right after sending the same text. */
    fun willPaste() {
        isPasting = true
        echo.reset()
    }

    /** Returns the message and leaves the box empty. Look at [effect] and [mentionsIn] first. */
    fun take(): FormattedText {
        val taken = formatted
        fieldState.clearText()
        formatting = null
        effect = null
        plainNames = emptySet()
        echo.messageSent(taken.text, mayBeDictated = hasWordInserts, nowMs())
        hasWordInserts = false
        isPasting = false
        return taken
    }

    /** Replaces the draft with what the formatting editor made of it. */
    fun set(draft: FormattedText, effect: MessageEffect? = null) {
        echo.reset()
        hasWordInserts = false
        fieldState.setTextAndPlaceCursorAtEnd(draft.text)
        // A bullet without words isn't a draft.
        formatting = draft.takeUnless { it.isPlain || it.text.isBlank() }
        this.effect = effect.takeUnless { draft.text.isBlank() }
        if (draft.text.isBlank()) plainNames = emptySet()
    }

    /** Puts back a message that couldn't be sent, before anything written since. */
    fun putBack(
        unsent: FormattedText,
        unsentEffect: MessageEffect? = null,
        unsentPlainNames: Set<String> = emptySet(),
    ) {
        val since = formatted
        set(if (since.text.isBlank()) unsent else unsent.followedBy(since), effect ?: unsentEffect)
        plainNames += unsentPlainNames
    }

    private fun withFormatting(words: String): FormattedText =
        if (words.isBlank()) FormattedText.plain(words) else formatting?.withText(words) ?: FormattedText.plain(words)
}
