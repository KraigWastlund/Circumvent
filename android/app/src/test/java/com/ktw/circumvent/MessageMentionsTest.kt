package com.ktw.circumvent

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.ui.ComposerDraft
import com.ktw.circumvent.ui.FormattedTextEditor
import com.ktw.circumvent.ui.MessageTextSizes
import com.ktw.circumvent.ui.formattedString
import com.ktw.circumvent.util.AccountDeletion
import com.ktw.circumvent.util.FormatChange
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.MentionCandidate
import com.ktw.circumvent.util.MessageMentions
import com.ktw.circumvent.util.RgbColor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageMentionsTest {
    private val ann = MentionCandidate("ann", "Ann")
    private val smith = MentionCandidate("smith", "Ann Smith", firstName = "Ann")
    private val zoe = MentionCandidate("zoe", "The Boss", otherNames = setOf("Zoë Annis"), firstName = "Zoë")
    private val will = MentionCandidate("will", "Will Jones", firstName = "Will")
    private val people = listOf(ann, smith, zoe, will)

    private fun mentioned(text: String, among: List<MentionCandidate> = people, plain: Set<String> = emptySet()) =
        MessageMentions.mentioned(text, among, plain)

    private fun highlighted(text: String, vararg names: String) =
        MessageMentions.ranges(text, names.toList()).map { text.substring(it.first, it.last + 1) }

    private fun help(text: String, cursor: Int = text.length, plain: Set<String> = emptySet()) =
        MessageMentions.help(text, cursor, people, plain)

    private fun suggested(text: String) = help(text)?.people.orEmpty().map { it.uid }

    @Test
    fun candidatesAreTheOtherMembersOfAGroup() {
        fun profile(uid: String, name: String, chatName: String? = null) =
            uid to PublicProfile(uid, name, "#2E6150", 0, chatDisplayName = chatName)
        val profiles = mapOf(
            profile("me", "Me"),
            profile("bob", "Bob Lee", "Bobby Boy"),
            profile("al", "Al"),
            profile("gone", AccountDeletion.DELETED_NAME),
        )
        val chat = Chat(
            id = "c", memberIds = listOf("me", "bob", "al", "gone", "unknown"), isGroup = true, title = "Family",
            createdBy = "me", createdAtEpochMs = 0, updatedAtEpochMs = 0, memberDisplayNames = mapOf("bob" to "Robert"),
        )
        val found = MessageMentions.candidates(chat, "me", profiles::get)
        assertEquals(listOf("al", "bob"), found.map { it.uid })
        assertNull(found[0].firstName)
        assertEquals("Robert", found[1].name)
        assertEquals(setOf("Bobby Boy", "Bob Lee"), found[1].otherNames)
        assertEquals("Bob", found[1].firstName)
        assertTrue(MessageMentions.candidates(chat.copy(isGroup = false), "me", profiles::get).isEmpty())
    }

    @Test
    fun findsNamesWithAndWithoutAnAt() {
        assertEquals(mapOf("ann" to "ann"), mentioned("ask ann, ok?"))
        assertEquals(mapOf("ann" to "Ann"), mentioned("@Ann"))
        assertEquals(mapOf("smith" to "Ann Smith"), mentioned("Ann Smith's car"))
        assertEquals(mapOf("zoe" to "THE BOSS"), mentioned("THE BOSS"))
        assertEquals(mapOf("zoe" to "Zoë"), mentioned("Zoë!"))
        assertEquals(mapOf("zoe" to "Zoë Annis"), mentioned("Zoë Annis"))
        // The first word of a Display Name.
        assertTrue(mentioned("the car").isEmpty())
    }

    @Test
    fun wordsThatOnlyContainANameDoNotCount() {
        listOf(
            "Annie", "Joann", "#Ann", "Ann@home", "Ann-Marie", "Mary_Ann", "ann@example.com", "example.com/Ann",
            "example.com/@Ann", "x@Ann",
        ).forEach { assertTrue(it, mentioned(it).isEmpty()) }
        assertEquals(setOf("ann"), mentioned("- Ann -").keys)
    }

    @Test
    fun sharedNames() {
        val twins = listOf(ann, MentionCandidate("ann2", "ann"))
        assertEquals(setOf("ann", "ann2"), mentioned("Ann", twins).keys)
        val sameFirst = listOf(smith, MentionCandidate("lee", "Ann Lee", firstName = "Ann"))
        assertTrue(mentioned("Ann and @Ann", sameFirst).isEmpty())
        // Who goes by the name in the chat comes before whose first name it is.
        assertEquals(setOf("ann"), mentioned("@Ann").keys)
    }

    @Test
    fun aNameKeptPlainOnlyCountsAfterAnAt() {
        assertEquals(setOf("will"), mentioned("will you?").keys)
        assertTrue(mentioned("will you?", plain = setOf("will")).isEmpty())
        assertEquals(mapOf("will" to "Will"), mentioned("will you, @Will?", plain = setOf("will")))
    }

    @Test
    fun highlightsOnlyThePlacesWithAnAtWhenThereAreAny() {
        assertEquals(listOf("@Will"), highlighted("@Will will you?", "Will"))
        assertEquals(listOf("will", "Will"), highlighted("will you, Will?", "Will"))
        assertEquals(listOf("@Ann Smith", "Ann"), highlighted("@Ann Smith and Ann", "Ann", "Ann Smith"))
        assertTrue(highlighted("Ann").isEmpty())
    }

    @Test
    fun atSuggestsPeople() {
        assertEquals(listOf("ann", "smith", "zoe", "will"), suggested("Hi @"))
        assertEquals(listOf("will"), suggested("@w"))
        assertEquals(listOf("zoe"), suggested("@zoe"))
        assertEquals(listOf("smith"), suggested("@sm"))
        assertEquals(listOf("smith"), suggested("@Ann S"))
        assertTrue(suggested("me@").isEmpty())
        assertTrue(suggested("@\nwi").isEmpty())
        assertNull(help("@will", cursor = 2))
    }

    @Test
    fun namesAreSuggestedFromThreeLetters() {
        assertTrue(suggested("ask wi").isEmpty())
        assertEquals(listOf("will"), suggested("ask wil"))
        assertEquals(4, help("ask wil")?.start)
        assertEquals(listOf("zoe"), suggested("the b"))
        assertTrue(suggested("smi").isEmpty())
        assertTrue(suggested("wil ").isEmpty())
        assertNull(MessageMentions.help("wil", 3, emptyList()))
    }

    @Test
    fun aDetectedNameCanBeKeptPlain() {
        val detected = help("I will", cursor = 4)?.detected
        assertEquals("will", detected?.written)
        assertEquals(setOf("will"), detected?.uids)
        assertEquals(emptyList<String>(), suggested("I will"))
        assertNull(help("I will", plain = detected!!.uids))
        assertNull(help("I will go"))
        assertNull(help("@Will"))
        // Someone else's longer name is still offered.
        assertEquals(listOf("smith"), suggested("Ann"))
    }

    @Test
    fun draftInsertsTheWholeNameAndForgetsChoicesOnceSent() {
        val draft = ComposerDraft { 0 }
        draft.mentionPeople = people
        draft.set(FormattedText.plain("ask wil").changingCharacters(0, 3, FormatChange.bold(true)))
        draft.insertMention(draft.mentionHelp!!, will)
        assertEquals("ask @Will Jones ", draft.text)
        assertEquals(draft.text.length, draft.fieldState.selection.end)
        assertTrue(draft.hasFormatting)
        assertNull(draft.mentionHelp)
        assertEquals(mapOf("will" to "Will Jones"), draft.mentionsIn(draft.text))

        draft.set(FormattedText.plain("will you"))
        draft.plainNames = setOf("will")
        assertTrue(draft.mentionsIn(draft.text).isEmpty())
        val unsent = draft.take()
        assertTrue(draft.plainNames.isEmpty())
        draft.putBack(unsent, unsentPlainNames = setOf("will"))
        assertTrue(draft.mentionsIn(draft.text).isEmpty())
    }

    @Test
    fun pickingBeforeASpaceAddsNoSecondOne() {
        val draft = ComposerDraft { 0 }
        draft.mentionPeople = people
        draft.set(FormattedText.plain("@wi ok"))
        draft.insertMention(MessageMentions.help(draft.text, 3, people)!!, will)
        assertEquals("@Will Jones ok", draft.text)
    }

    @Test
    fun formattingEditorInsertsAndUndoes() {
        val editor = FormattedTextEditor(FormattedText.plain("hi @zo"))
        editor.insertMention(help("hi @zo")!!, zoe)
        assertEquals("hi @The Boss ", editor.text.text)
        assertEquals(editor.text.text.length, editor.selectionEnd)
        editor.undo()
        assertEquals("hi @zo", editor.text.text)
    }

    @Test
    fun mapperSkipsWhatIsNotAName() {
        val data = mapOf(
            "senderId" to "a", "type" to "text", "text" to "Hi @Ann", "createdAt" to 1L,
            "mentions" to mapOf("ann" to "Ann", "b" to 3, "c" to ""),
        )
        assertEquals(mapOf("ann" to "Ann"), FirestoreMapper.message("m", "c", data)?.mentions)
        assertEquals(emptyMap<String, String>(), FirestoreMapper.message("m", "c", data + ("mentions" to "Ann"))?.mentions)
    }

    @Test
    fun mentionsAreBoldAndTintedInTheMessage() {
        val words = FormattedText.plain("Hi Ann, ok").changingCharacters(4, 10, FormatChange.italic(true))
        val shown = formattedString(
            words, emptyList(), Color.Black, RgbColor(255, 255, 255), MessageTextSizes.BODY,
            mentions = MessageMentions.ranges(words.text, listOf("Ann")),
        ) {}
        fun isMention(index: Int) = shown.spanStyles.any {
            index in it.start until it.end && it.item.fontWeight == FontWeight.Bold &&
                it.item.background == Color.Black.copy(alpha = 0.15f)
        }
        assertEquals(listOf(3, 4, 5), words.text.indices.filter(::isMention))
        assertFalse(isMention(6))
    }
}
