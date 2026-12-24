package com.ktw.circumvent

import com.ktw.circumvent.data.DraftStorage
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.MessageDrafts
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.ui.ComposerDraft
import com.ktw.circumvent.ui.ComposerMenu
import com.ktw.circumvent.ui.EffectMotion
import com.ktw.circumvent.ui.MessageEffects
import com.ktw.circumvent.ui.RowEffect
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.MessageDeletion
import com.ktw.circumvent.util.MessageEditing
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageEffectTest {
    private fun message(id: String, at: Long, effect: MessageEffect? = MessageEffect.CONFETTI) =
        Message(id, "c1", "bob", MessageType.TEXT, "Hi", effect = effect, createdAtEpochMs = at)

    private fun MessageEffects.finishAll(): List<String> = buildList {
        while (true) {
            val play = playing ?: break
            add(play.messageId)
            finished(play)
        }
    }

    /** The iPhone app and the Firestore rules know exactly these. */
    @Test
    fun storedValues() {
        assertEquals(
            listOf(
                "confetti", "balloons", "fireworks", "boom", "hearts", "kiss", "lasers", "disco",
                "shout", "slam", "snow", "stars", "spotlight", "invisibleInk",
            ),
            MessageEffect.entries.map { it.wireValue },
        )
        MessageEffect.entries.forEach { assertEquals(it, MessageEffect.fromWire(it.wireValue)) }
        assertNull(MessageEffect.fromWire("glitter"))
        assertNull(MessageEffect.fromWire(null))
        assertEquals(MessageEffect.entries, MessageEffect.Group.entries.flatMap { it.effects })
    }

    /** The marker on a message looks the same on the iPhone (MessageEffect.swift). */
    @Test
    fun symbols() {
        assertEquals(
            listOf("🎉", "🎈", "🎆", "💥", "❤️", "💋", "⚡️", "🪩", "📣", "🔨", "❄️", "✨", "🔦", "🫥"),
            MessageEffect.entries.map { it.emoji },
        )
        // Newer than Android 8 to 12.
        assertEquals(listOf("🪩", "🫥"), MessageEffect.entries.filter { it.olderEmoji != null }.map { it.emoji })
    }

    @Test
    fun invisibleInkKeepsItsMarkerWhenRevealed() {
        val effects = MessageEffects()
        val ink = message("m1", 1, MessageEffect.INVISIBLE_INK)
        assertEquals("Has Invisible Ink effect", RowEffect.of(effects, ink)?.description)
        effects.tapped(ink, animate = false)
        assertFalse(effects.isHidden(ink))
        assertEquals("Has Invisible Ink effect", RowEffect.of(effects, ink)?.description)
        assertNull(RowEffect.of(effects, message("m2", 1, null)))
    }

    @Test
    fun mapperReadsTheEffectOfTextMessagesOnly() {
        val data = mapOf("senderId" to "bob", "type" to "text", "text" to "Hi", "createdAt" to 1L, "celebration" to "invisibleInk")
        fun effect(data: Map<String, Any>) = FirestoreMapper.message("m1", "c1", data)!!.effect
        assertEquals(MessageEffect.INVISIBLE_INK, effect(data))
        assertNull(effect(data - "celebration"))
        assertNull(effect(data + ("celebration" to 7)))
        assertNull(effect(data + ("poll" to mapOf("question" to "?"))))
        assertNull(effect(data + mapOf("type" to "image", "mediaPath" to "x")))
        assertNull(effect(data + ("deleted" to true)))
        assertTrue("celebration" in MessageDeletion.clearedFields)
        // Previews stay plain text.
        assertEquals("Hi", MessageHelpers.previewText(FirestoreMapper.message("m1", "c1", data)!!))
    }

    @Test
    fun playsOnceOnArrival() {
        val effects = MessageEffects()
        val old = message("old", 10)
        val missed = message("missed", 30)
        // Nothing before the chat says what was read.
        effects.arrived(listOf(old, missed), animate = true)
        assertNull(effects.playing)
        effects.opened(20)
        effects.arrived(listOf(old, missed), animate = true)
        assertEquals(listOf("missed"), effects.finishAll())
        effects.arrived(listOf(old, missed), animate = true)
        assertNull(effects.playing)
        effects.arrived(listOf(old, missed, message("plain", 40, null), message("live", 50)), animate = true)
        assertEquals(listOf("live"), effects.finishAll())
        // Coming back to the app doesn't start over.
        effects.opened(5)
        effects.arrived(listOf(old, missed), animate = true)
        assertNull(effects.playing)
    }

    @Test
    fun onlyTheLastFewMissedOnesPlay() {
        val effects = MessageEffects()
        effects.opened(null)
        effects.arrived((1L..6L).map { message("m$it", it) }, animate = true)
        assertEquals(listOf("m4", "m5", "m6"), effects.finishAll())
    }

    @Test
    fun withoutAnimationsNothingPlaysThenOrLater() {
        val effects = MessageEffects()
        effects.opened(0)
        effects.arrived(listOf(message("m1", 1)), animate = false)
        effects.tapped(message("m1", 1), animate = false)
        assertNull(effects.playing)
        effects.arrived(listOf(message("m1", 1)), animate = true)
        assertNull(effects.playing)
    }

    @Test
    fun tapPlaysAgain() {
        val effects = MessageEffects()
        effects.tapped(message("m1", 1), animate = true)
        val first = effects.playing!!
        effects.time = 2f
        effects.tapped(message("m1", 1), animate = true)
        assertEquals(0f, effects.time)
        // The end of the first one doesn't stop the second.
        effects.finished(first)
        assertEquals("m1", effects.playing?.messageId)
        effects.tapped(message("m2", 1, null), animate = true)
        assertEquals("m1", effects.playing?.messageId)
    }

    @Test
    fun invisibleInkWaitsForATap() {
        val effects = MessageEffects()
        val ink = message("m1", 1, MessageEffect.INVISIBLE_INK)
        effects.opened(0)
        effects.arrived(listOf(ink), animate = true)
        assertNull(effects.playing)
        assertTrue(effects.isHidden(ink))
        // Also with animations off.
        effects.tapped(ink, animate = false)
        assertFalse(effects.isHidden(ink))
        effects.tapped(ink, animate = true)
        assertTrue(effects.isHidden(ink))
        assertFalse(effects.isHidden(ink.copy(isDeleted = true)))
        assertNull(RowEffect.of(effects, ink.copy(isDeleted = true)))
    }

    @Test
    fun messagesEndUpWhereTheyWere() {
        MessageEffect.entries.filter { EffectMotion.duration(it) > 0 }.forEach { effect ->
            val end = EffectMotion.duration(effect)
            val bubble = EffectMotion.bubble(effect, end, maxScale = 1.5f)
            assertEquals(effect.name, 1f, bubble.scale, 0.001f)
            assertEquals(effect.name, 0f, bubble.shiftDp, 0.001f)
            assertEquals(effect.name, 1f, bubble.alpha, 0.001f)
            assertEquals(effect.name, 0f, EffectMotion.shakeDp(effect, end), 0.001f)
            assertEquals(effect.name, 0f, EffectMotion.fade(effect, end), 0.001f)
        }
        assertEquals(1.5f, EffectMotion.bubble(MessageEffect.SHOUT, 0.7f, maxScale = 1.5f).scale, 0.001f)
        assertTrue(EffectMotion.DISCO_COLORS_PER_SECOND < 3)
    }

    @Test
    fun editingCanChangeOnlyTheEffect() {
        val sent = message("m1", 1)
        val same = MessageEditing.startingText(sent)
        assertFalse(MessageEditing.canSave(same, sent))
        assertFalse(MessageEditing.canSave(same, sent, MessageEffect.CONFETTI))
        assertTrue(MessageEditing.canSave(same, sent, MessageEffect.SNOW))
        assertTrue(MessageEditing.canSave(same, sent, null))
        assertFalse(MessageEditing.canSave(FormattedText.plain(" "), sent, null))
    }

    @Test
    fun draftKeepsItsEffect() {
        val draft = ComposerDraft()
        draft.set(FormattedText.plain("Hi"), MessageEffect.HEARTS)
        assertEquals(MessageEffect.HEARTS, draft.effect)
        assertEquals("Hi", draft.take().text)
        assertNull(draft.effect)
        draft.putBack(FormattedText.plain("Hi"), MessageEffect.HEARTS)
        assertEquals(MessageEffect.HEARTS, draft.effect)
        draft.set(FormattedText.plain(" "), MessageEffect.HEARTS)
        assertNull(draft.effect)
    }

    @Test
    fun savedDraftKeepsItsEffect() {
        val entries = mutableMapOf<String, String>()
        val storage = object : DraftStorage {
            override fun keys() = entries.keys.toSet()
            override fun get(key: String) = entries[key]
            override fun set(key: String, value: String?) {
                if (value == null) entries.remove(key) else entries[key] = value
            }
        }
        val drafts = MessageDrafts(storage).apply { keepOnly("alice") }
        val hi = FormattedText.plain("Hi")
        drafts.open("alice", "c1").save(hi, MessageEffect.SNOW)
        assertEquals(MessageEffect.SNOW, drafts.open("alice", "c1").effect)
        // Only the effect changed.
        drafts.open("alice", "c1").save(hi, null)
        assertNull(drafts.open("alice", "c1").effect)
        assertEquals("Hi", drafts.open("alice", "c1").text.text)
    }

    @Test
    fun plusButtonShowsTheEffect() {
        assertNull(ComposerMenu().badge)
        assertNull(ComposerMenu().draftState)
        assertEquals("Aa", ComposerMenu(hasFormatting = true).badge)
        val both = ComposerMenu(hasFormatting = true, effect = MessageEffect.SNOW)
        assertEquals(MessageEffect.SNOW.emoji, both.badge)
        assertEquals("Draft has formatting and the Snow effect", both.draftState)
    }
}
