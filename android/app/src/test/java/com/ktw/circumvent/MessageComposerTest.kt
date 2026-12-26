package com.ktw.circumvent

import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.TriviaLevel
import com.ktw.circumvent.ui.ComposerDraft
import com.ktw.circumvent.ui.ComposerMenu
import com.ktw.circumvent.ui.composerMaxLines
import com.ktw.circumvent.util.FormatChange
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.LineFormat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
        assertEquals("Can you pick up the kids", draft.take().text)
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

    private fun boldWords(text: FormattedText) =
        text.formatRuns.filter { it.format.bold }.map { text.text.substring(it.start, it.end) }

    @Test
    fun formattingStaysWithTheDraft() {
        val formatted = FormattedText.plain("Dinner at five").changingCharacters(10, 14, FormatChange.bold(true))
        draft.set(formatted)
        assertEquals("Dinner at five", draft.text)
        assertTrue(draft.hasFormatting)
        enter("Lunch at five")
        enter("Our lunch at five")
        assertEquals(listOf("five"), boldWords(draft.formatted))
        assertEquals(listOf("five"), boldWords(draft.take()))
        assertFalse(draft.hasFormatting)
        assertEquals("", draft.text)

        draft.set(formatted)
        enter("")
        assertFalse(draft.hasFormatting)
        type("Hi")
        assertFalse(draft.hasFormatting)
    }

    @Test
    fun formattingComesBackWithAnUnsentMessage() {
        draft.set(FormattedText.plain("Yes").changingCharacters(0, 3, FormatChange.bold(true)))
        val unsent = draft.take()
        type("Ok")
        draft.putBack(unsent)
        assertEquals("Yes\nOk", draft.text)
        assertEquals(listOf("Yes"), boldWords(draft.formatted))
    }

    @Test
    fun aBulletWithoutWordsIsNoDraft() {
        draft.set(FormattedText.plain("").changingLines(0, 0, FormatChange.list(LineFormat.ListKind.BULLET)))
        assertFalse(draft.hasFormatting)
    }

    @Test
    fun menuShowsOnlyWhatWorks() {
        assertTrue(ComposerMenu().items.isEmpty())
        assertEquals(listOf("Photo Library", "GIF"), ComposerMenu(onGif = {}, onPhotoLibrary = {}).items.map { it.label })
        assertEquals(
            listOf("Photo Library", "Take Photo", "Take Video", "GIF", "Games", "Lists", "Format Text"),
            ComposerMenu({}, {}, {}, {}, {}, {}, {}).items.map { it.label },
        )
        assertEquals(listOf("Edit Formatting"), ComposerMenu(onFormat = {}, hasFormatting = true).items.map { it.label })
    }

    @Test
    fun gamesAreBehindTheirOwnRow() {
        val started = mutableListOf<GameKind>()
        val menu = ComposerMenu(onGif = {}, onGame = { started += it }, onLists = {}, isTriviaReady = true)
        assertEquals(listOf("GIF", "Games", "Lists"), menu.items.map { it.label })
        assertTrue(menu.items.all { it.section == null })
        menu.itemsBehind(listOf("Games")).forEach { it.onClick() }
        // Trivia starts from its levels only.
        assertEquals(GameKind.all.filter { it !is GameKind.TriviaGame }.toSet(), started.toSet())
        assertEquals(8, started.size)
        assertEquals(listOf("Lists"), ComposerMenu(onLists = {}, isTriviaReady = true).items.map { it.label })
    }

    @Test
    fun liveGamesHaveTheirOwnSection() {
        val games = ComposerMenu(onGame = {}, isTriviaReady = true).itemsBehind(listOf("Games"))
        assertEquals(
            listOf(
                "Live" to listOf("Word Fuse", "Doodle Guess"),
                "Daily" to listOf("Trivia", "Daily Word", "Gem Blitz", "Word Rush", "Four of a Kind", "2048 Sprint", "Mini Sudoku"),
            ),
            games.groupBy { it.section }.map { (section, rows) -> section to rows.map { it.label } },
        )
        // Each section is in one piece, so its heading shows once.
        assertEquals(1, games.zipWithNext().count { (above, below) -> above.section != below.section })
    }

    @Test
    fun triviaIsThereOnlyWhileQuestionsAreLoaded() {
        val started = mutableListOf<GameKind>()
        fun menu(isReady: Boolean) = ComposerMenu(onGame = { started += it }, onLists = {}, isTriviaReady = isReady)
        val menu = menu(isReady = true)
        assertEquals(listOf("Games", "Lists"), menu.itemsBehind(emptyList()).map { it.label })
        assertTrue("Trivia" in menu.itemsBehind(listOf("Games")).map { it.label })
        val levels = menu.itemsBehind(listOf("Games", "Trivia"))
        assertEquals(listOf("Easy", "Medium", "Hard", "Mixed"), levels.map { it.label })
        levels.forEach { it.onClick() }
        assertEquals(TriviaLevel.entries.map { GameKind.TriviaGame(it) }, started)
        assertFalse("Trivia" in menu(isReady = false).itemsBehind(listOf("Games")).map { it.label })
        // Taken away while its levels show.
        assertEquals(listOf("Games", "Lists"), menu(isReady = false).itemsBehind(listOf("Games", "Trivia")).map { it.label })
        assertTrue(ComposerMenu(isTriviaReady = true).items.isEmpty())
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
