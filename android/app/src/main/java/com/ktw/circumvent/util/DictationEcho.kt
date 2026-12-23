package com.ktw.circumvent.util

import java.text.BreakIterator

/**
 * Voice typing can finish after Send emptied the message box, and then writes the already sent
 * text (or the end of it) back, all at once or word by word. This spots those late writes so they
 * can be dropped, without touching a new message the person starts right after sending.
 *
 * The iPhone app's `DictationEcho`, except that Android keyboards don't say when they are
 * dictating. Has no clock of its own (callers pass the time), so it can be unit tested.
 */
class DictationEcho {
    private var sentWords = emptyList<String>()
    private var lastActivityMs: Long? = null
    private var lastDraft = ""
    private var typedLetters = 0

    /**
     * Call when a message is sent and the box is emptied.
     * [mayBeDictated]: whole words were added at once while writing it. Text typed letter by
     * letter can't come back, so nothing is dropped after it.
     */
    fun messageSent(text: String, mayBeDictated: Boolean, nowMs: Long) {
        reset()
        if (!mayBeDictated) return
        sentWords = words(text)
        lastActivityMs = nowMs
    }

    /** Call when text is put in the box on purpose: a paste, or a message that couldn't be sent. */
    fun reset() {
        sentWords = emptyList()
        lastActivityMs = null
        lastDraft = ""
        typedLetters = 0
    }

    /** Call for every change by the keyboard. True when [draft] is sent text written back. */
    fun shouldClear(draft: String, nowMs: Long): Boolean {
        val elapsed = nowMs - (lastActivityMs ?: return false)
        if (elapsed > WINDOW_MS) {
            reset()
            return false
        }

        val inserted = insertedText(lastDraft, draft)
        lastDraft = draft
        if (inserted.length == 1 && inserted[0].isLetter()) {
            typedLetters += 1
            // One letter can be a dictated "I"; two in a row is someone typing.
            if (typedLetters >= 2) {
                reset()
                return false
            }
        }

        val draftWords = words(draft)
        if (draftWords.isEmpty() || inserted.isEmpty()) return false
        val isRecent = elapsed <= STRICT_WINDOW_MS
        if (!matchesSentText(draftWords, minimumShare = if (isRecent) 0.6 else 0.8)) return false

        // Typing adds a character at a time; swipe typing and suggestions add one word.
        // Only dictation (or a paste, which callers reset for) adds several words at once.
        val severalAtOnce = words(inserted).size >= 2
        val isLastWord = elapsed <= LAST_WORD_WINDOW_MS && draftWords == sentWords.takeLast(1)
        val wordByWord = isRecent && typedLetters == 0 &&
            (draftWords.size >= 2 || draftWords == sentWords || isLastWord)
        if (severalAtOnce || wordByWord) {
            lastActivityMs = nowMs
            lastDraft = ""
            typedLetters = 0
            return true
        }
        // Maybe the first word of an echo: allow time for the next one.
        if (isRecent) lastActivityMs = nowMs
        return false
    }

    /**
     * Not an exact match with the start or end of the sent text, because the final transcription
     * may revise a word ("five" becomes "5"). Anywhere else it must be exact.
     */
    private fun matchesSentText(words: List<String>, minimumShare: Double): Boolean {
        val needed = words.size * minimumShare
        val ends = listOf(sentWords.takeLast(words.size + 2), sentWords.take(words.size + 2))
        return ends.any { commonSubsequenceLength(words, it) >= needed } ||
            sentWords.windowed(words.size).any { it == words }
    }

    companion object {
        /** How long after a send (or the last late write) several sent words at once are an echo. */
        const val WINDOW_MS = 10_000L

        /** The same for word by word and looser matches. Shorter than starting a new dictation takes. */
        const val STRICT_WINDOW_MS = 4_000L

        /** The same for only the last word of a longer message, which could also be a new message. */
        const val LAST_WORD_WINDOW_MS = 1_500L

        /** The part of [new] that isn't at the start of [old]. */
        fun insertedText(old: String, new: String): String = new.substring(new.commonPrefixWith(old).length)

        /** Lowercased words without punctuation. Also splits languages written without spaces. */
        fun words(text: String): List<String> {
            val breaks = BreakIterator.getWordInstance()
            breaks.setText(text)
            val result = mutableListOf<String>()
            var start = breaks.first()
            var end = breaks.next()
            while (end != BreakIterator.DONE) {
                val word = text.substring(start, end)
                if (word.any(Char::isLetterOrDigit)) result += word.lowercase()
                start = end
                end = breaks.next()
            }
            return result
        }

        private fun commonSubsequenceLength(a: List<String>, b: List<String>): Int {
            val row = IntArray(b.size + 1)
            for (x in a) {
                var diagonal = 0
                b.forEachIndexed { j, y ->
                    val above = row[j + 1]
                    row[j + 1] = if (x == y) diagonal + 1 else maxOf(above, row[j])
                    diagonal = above
                }
            }
            return row[b.size]
        }
    }
}
