package com.ktw.circumvent

import com.ktw.circumvent.ui.ComposerDraft
import com.ktw.circumvent.ui.ComposerMenu
import com.ktw.circumvent.ui.composerMaxLines
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageComposerTest {
    private var now = 1_000L
    private val draft = ComposerDraft { now }

    /** A change by the keyboard, which goes through the filter. */
    private fun enter(text: String) {
        draft.fieldState.edit {
            replace(0, length, text)
            with(draft.inputFilter) { transformInput() }
        }
    }

    private fun type(text: String) = text.indices.forEach { enter(text.substring(0, it + 1)) }

    @Test
    fun boxStaysEmptyWhenVoiceTypingAddsWordsAfterSend() {
        enter("Can you pick up")
        enter("Can you pick up the kids")
        assertEquals("Can you pick up the kids", draft.take())
        assertEquals("", draft.text)
        now += 300
        enter("pick up the kids")
        assertEquals("", draft.text)
        now += 300
        enter("Can you pick up the kids")
        assertEquals("", draft.text)
        now += 300
        type("Thanks")
        assertEquals("Thanks", draft.text)
    }

    @Test
    fun pastingTheSentTextAgainIsKept() {
        enter("Can you pick up the kids")
        draft.take()
        draft.willPaste()
        enter("Can you pick up the kids")
        assertEquals("Can you pick up the kids", draft.text)
    }

    @Test
    fun unsentMessageComesBackBeforeWhatWasWrittenSince() {
        enter("See you soon")
        val unsent = draft.take()
        draft.putBack(unsent)
        assertEquals("See you soon", draft.text)
        draft.take()
        type("Ok")
        draft.putBack(unsent)
        assertEquals("See you soon\nOk", draft.text)
    }

    @Test
    fun menuShowsOnlyWhatWorks() {
        assertTrue(ComposerMenu().items.isEmpty())
        assertEquals(listOf("Photo Library", "GIF"), ComposerMenu(onGif = {}, onPhotoLibrary = {}).items.map { it.label })
        assertEquals(
            listOf("Photo Library", "Take Photo", "Take Video", "GIF", "Format Text"),
            ComposerMenu({}, {}, {}, {}, {}).items.map { it.label },
        )
        assertEquals(listOf("Edit Formatting"), ComposerMenu(onFormat = {}, hasFormatting = true).items.map { it.label })
    }

    @Test
    fun boxLeavesRoomForMessages() {
        // Heights in dp: a usual phone with the keyboard up, a small one, very large text, landscape.
        assertEquals(7, composerMaxLines(400f, 136f, 24f))
        assertEquals(4, composerMaxLines(244f, 136f, 24f))
        assertEquals(5, composerMaxLines(400f, 136f, 48f))
        assertEquals(1, composerMaxLines(70f, 136f, 24f))
        assertEquals(7, composerMaxLines(0f, 136f, 24f))
    }
}
