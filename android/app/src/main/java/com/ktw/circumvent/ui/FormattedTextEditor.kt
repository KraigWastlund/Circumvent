package com.ktw.circumvent.ui

import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.util.FormatChange
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.LineFormat
import com.ktw.circumvent.util.MentionCandidate
import com.ktw.circumvent.util.MentionHelp
import com.ktw.circumvent.util.TextFormat

/**
 * Text being edited with formatting tools: the words, the selection and the undo steps. The
 * formatting lives here and not in the text field, which only shows it, so autocorrect, voice
 * typing and paste can't lose or invent any. Same behavior as RichTextEditorController on the iPhone.
 */
class FormattedTextEditor(start: FormattedText, startEffect: MessageEffect? = null) {
    private class Step(val text: FormattedText, val selectionStart: Int, val selectionEnd: Int)

    /** The last change of the words, which the next letter may belong to. */
    private class Typing(val isInsert: Boolean, val cursor: Int, val endsWithSpace: Boolean)

    var text by mutableStateOf(start)
        private set
    var selectionStart by mutableStateOf(start.text.length)
        private set
    var selectionEnd by mutableStateOf(start.text.length)
        private set

    /** For the whole message. Not an undo step: the row of effects shows it, and one tap takes it back. */
    var effect by mutableStateOf(startEffect)

    /** The style of what is typed next. */
    private var typingStyle by mutableStateOf(start.typingStyle(start.text.length).orEmpty())
    private var undoSteps by mutableStateOf(emptyList<Step>())
    private var redoSteps by mutableStateOf(emptyList<Step>())
    private var lastTyping: Typing? = null

    /** Tells the text field about changes that didn't come from it. */
    internal var onChanged: (() -> Unit)? = null

    val canUndo: Boolean get() = undoSteps.isNotEmpty()
    val canRedo: Boolean get() = redoSteps.isNotEmpty()

    /** Of the selection, or of what is typed next. */
    val currentFormat: TextFormat by derivedStateOf {
        if (selectionStart < selectionEnd) text.commonFormat(selectionStart, selectionEnd) else TextFormat.of(typingStyle)
    }
    val currentLineFormat: LineFormat by derivedStateOf { text.commonLineFormat(selectionStart, selectionEnd) }

    // Formatting

    fun toggleBold() = format(FormatChange.bold(!currentFormat.bold))
    fun toggleItalic() = format(FormatChange.italic(!currentFormat.italic))
    fun toggleUnderline() = format(FormatChange.underline(!currentFormat.underline))
    fun toggleStrikethrough() = format(FormatChange.strikethrough(!currentFormat.strikethrough))

    /** Changes the selected characters, or what is typed next. */
    fun format(change: FormatChange) {
        if (selectionStart == selectionEnd) {
            typingStyle = change.applyTo(typingStyle)
        } else {
            show(text.changingCharacters(selectionStart, selectionEnd, change))
        }
    }

    /** Turns the list off when the selected lines already are one. */
    fun toggleList(list: LineFormat.ListKind) {
        val new = if (currentLineFormat.list == list) LineFormat.ListKind.NONE else list
        formatLines(FormatChange.list(new))
    }

    fun align(alignment: LineFormat.Alignment) = formatLines(FormatChange.alignment(alignment))

    private fun formatLines(change: FormatChange) = show(text.changingLines(selectionStart, selectionEnd, change))

    private fun show(formatted: FormattedText) {
        if (formatted.looksLike(text)) return
        addUndoStep()
        lastTyping = null
        text = formatted
        onChanged?.invoke()
    }

    /**
     * Return on an empty list item and Delete at the start of any item take that line out of its
     * list. False when the line at [at] isn't in one, or [at] isn't its start.
     */
    fun endList(at: Int, onlyIfEmpty: Boolean): Boolean {
        val line = text.formattedLines[text.lineIndex(at)]
        if (line.format.list == LineFormat.ListKind.NONE || at != line.start) return false
        if (onlyIfEmpty && line.end > line.start) return false
        show(text.changingLines(at, at, FormatChange.list(LineFormat.ListKind.NONE)))
        return true
    }

    // Changes in the text field

    /** The text field replaced [removed] characters at [start] with [added]. */
    fun onReplaced(start: Int, removed: Int, added: String) {
        val old = text
        val new = old.replace(start, start + removed, added, typingStyle)
        if (new === old) return

        // One undo step for each word typed or deleted, as elsewhere on the phone.
        val from = old.text.commonPrefixWith(new.text).length
        val growth = new.text.length - old.text.length
        val isInsert = growth > 0 && new.text.endsWith(old.text.substring(from))
        val isDelete = growth < 0 && old.text.endsWith(new.text.substring(from))
        val last = lastTyping
        val continues = last != null && when {
            isInsert -> last.isInsert && last.cursor == start + added.length - growth &&
                !(last.endsWithSpace && !added.last().isWhitespace())
            isDelete -> !last.isInsert && last.cursor == start + removed
            else -> false
        }
        if (continues) redoSteps = emptyList() else addUndoStep()
        lastTyping = if (isInsert || isDelete) {
            Typing(isInsert, start + added.length, added.lastOrNull()?.isWhitespace() == true)
        } else {
            null
        }

        text = new
        select(start + added.length, start + added.length)
    }

    /** Puts a member's whole name in place of what was typed of it. */
    fun insertMention(help: MentionHelp, person: MentionCandidate) {
        if (help.end > text.text.length) return
        onReplaced(help.start, help.end - help.start, help.replacement(text.text, person))
        lastTyping = null
        onChanged?.invoke()
    }

    fun select(start: Int, end: Int) {
        val from = minOf(start, end).coerceIn(0, text.text.length)
        val to = maxOf(start, end).coerceIn(0, text.text.length)
        if (from == selectionStart && to == selectionEnd) return
        selectionStart = from
        selectionEnd = to
        // On an empty line, typing goes on in the style it had.
        if (from == to) text.typingStyle(from)?.let { typingStyle = it }
    }

    // Undo

    fun undo() {
        val step = undoSteps.lastOrNull() ?: return
        redoSteps = redoSteps + currentStep()
        undoSteps = undoSteps.dropLast(1)
        goTo(step)
    }

    fun redo() {
        val step = redoSteps.lastOrNull() ?: return
        undoSteps = undoSteps + currentStep()
        redoSteps = redoSteps.dropLast(1)
        goTo(step)
    }

    private fun goTo(step: Step) {
        lastTyping = null
        text = step.text
        selectionStart = step.selectionStart
        selectionEnd = step.selectionEnd
        typingStyle = text.typingStyle(selectionStart).orEmpty()
        onChanged?.invoke()
    }

    private fun currentStep() = Step(text, selectionStart, selectionEnd)

    private fun addUndoStep() {
        var steps = (undoSteps + currentStep()).takeLast(MAX_STEPS)
        // Very long pasted texts would fill the phone's memory.
        while (steps.size > 1 && steps.sumOf { it.text.text.length } > MAX_STEP_CHARACTERS) steps = steps.drop(1)
        undoSteps = steps
        redoSteps = emptyList()
    }

    private companion object {
        const val MAX_STEPS = 100
        const val MAX_STEP_CHARACTERS = 500_000
    }
}

/**
 * An edit of a sent message in progress.
 *
 * @property errorText Why the previous attempt to save this text failed.
 */
class MessageEditDraft(
    val message: Message,
    text: FormattedText,
    effect: MessageEffect? = message.effect,
    val errorText: String? = null,
) {
    val editor = FormattedTextEditor(text, effect)
}
