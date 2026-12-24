package com.ktw.circumvent

import com.ktw.circumvent.ui.HoldToRecord
import com.ktw.circumvent.ui.PickerSizes
import com.ktw.circumvent.ui.RecordPicker
import com.ktw.circumvent.ui.RecordPicker.Choice
import com.ktw.circumvent.ui.RecordPicker.Phase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RecordPickerTest {
    private class FakeTarget : HoldToRecord {
        val calls = mutableListOf<String>()
        override var slid = 0f
        override var isHeld = false
        override var hint: String? = null
        override var holdHint = ""

        override fun start(held: Boolean) {
            calls += if (held) "hold" else "start"
            isHeld = held
        }

        override fun slide(distance: Float, cancelDistance: Float) {
            if (!isHeld) return
            slid = distance
            if (distance >= cancelDistance) {
                calls += "cancel"
                isHeld = false
            }
        }

        override fun release() {
            if (isHeld) calls += "send"
            isHeld = false
        }

        override fun loseTouch() {
            if (isHeld) calls += "interrupt"
            isHeld = false
        }
    }

    private val sizes = PickerSizes(choice = 56f, gap = 12f, cancelDistance = 110f)
    private val voice = FakeTarget()
    private val video = FakeTarget()
    private var time = 1_000L
    private fun picker(isLiveMode: Boolean = true) = RecordPicker(voice, video, isLiveMode, now = { time })
    private fun RecordPicker.moveTo(towardsStart: Float, above: Float, after: Long = 10) {
        time += after
        move(towardsStart, above, time, sizes)
    }

    @Test
    fun theMicrophoneIsFirstAndBothAreAbove() {
        assertEquals(Choice.VOICE, RecordPicker.choiceAt(28f, 40f, sizes))
        assertEquals(Choice.VIDEO, RecordPicker.choiceAt(-28f, 40f, sizes))
        // On the button itself, sliding sideways from it, and past the two.
        assertNull(RecordPicker.choiceAt(0f, -24f, sizes))
        assertNull(RecordPicker.choiceAt(60f, -24f, sizes))
        assertNull(RecordPicker.choiceAt(28f, 120f, sizes))
        assertNull(RecordPicker.choiceAt(90f, 40f, sizes))
    }

    @Test
    fun holdingSlidingAndLiftingSends() {
        val picker = picker()
        picker.press()
        assertTrue(picker.isShown)
        assertNull(picker.msUntilChosen(time))
        picker.moveTo(-28f, 40f)
        assertEquals(emptyList<String>(), video.calls)
        // The finger rests.
        assertEquals(RecordPicker.REST_MS, picker.msUntilChosen(time))
        picker.chooseHeld()
        assertEquals(Phase.CHOSEN, picker.phase)
        assertTrue(picker.isShown)
        assertNull(picker.msUntilChosen(time))
        picker.lift()
        assertEquals(listOf("hold", "send"), video.calls)
        assertEquals(emptyList<String>(), voice.calls)
        assertEquals(Phase.CLOSED, picker.phase)
    }

    @Test
    fun aFingerThatKeepsMovingAlsoChooses() {
        val picker = picker()
        picker.press()
        picker.moveTo(28f, 40f)
        picker.moveTo(30f, 41f, after = 60)
        assertEquals(emptyList<String>(), voice.calls)
        picker.moveTo(29f, 42f, after = 60)
        assertEquals(listOf("hold"), voice.calls)
    }

    @Test
    fun crossingOneReachesTheOther() {
        val picker = picker()
        picker.press()
        picker.moveTo(20f, 40f)
        picker.moveTo(-20f, 40f, after = 100)
        picker.moveTo(-28f, 40f, after = 100)
        assertEquals(emptyList<String>(), voice.calls + video.calls)
        picker.moveTo(-28f, 40f, after = 20)
        assertEquals(listOf("hold"), video.calls)
    }

    @Test
    fun slidingAwayCancelsFromWhereItStarted() {
        val picker = picker()
        picker.press()
        picker.moveTo(28f, 40f)
        picker.chooseHeld()
        picker.moveTo(128f, 0f)
        assertEquals(100f, voice.slid)
        assertTrue(voice.isHeld)
        picker.moveTo(138f, 0f)
        assertFalse(picker.isShown)
        // Back over the camera: nothing starts any more.
        picker.moveTo(-28f, 40f)
        picker.moveTo(-28f, 40f, after = 500)
        picker.lift()
        assertEquals(listOf("hold", "cancel"), voice.calls)
        assertEquals(emptyList<String>(), video.calls)
    }

    @Test
    fun liftingElsewhereRecordsNothing() {
        val picker = picker()
        picker.press()
        picker.lift()
        assertNotNull(voice.hint)
        picker.press()
        assertNull(voice.hint)
        // Lifted too soon.
        picker.moveTo(28f, 40f)
        picker.lift()
        assertEquals(emptyList<String>(), voice.calls + video.calls)
        assertEquals(Phase.CLOSED, picker.phase)
    }

    @Test
    fun aLostTouchInterrupts() {
        val picker = picker()
        picker.press()
        picker.loseTouch()
        assertNull(voice.hint)
        picker.press()
        picker.moveTo(28f, 40f)
        picker.chooseHeld()
        picker.loseTouch()
        assertEquals(listOf("hold", "interrupt"), voice.calls)
        assertEquals(Phase.CLOSED, picker.phase)
    }

    @Test
    fun withoutLiveModeTwoTapsStart() {
        val picker = picker(isLiveMode = false)
        picker.tap()
        assertEquals(Phase.OPEN, picker.phase)
        picker.choose(Choice.VIDEO)
        assertEquals(listOf("start"), video.calls)
        assertFalse(picker.isShown)
        picker.tap()
        picker.choose(Choice.VOICE)
        assertEquals(listOf("start"), voice.calls)
    }

    @Test
    fun tappingAgainCloses() {
        val picker = picker(isLiveMode = false)
        picker.tap()
        picker.tap()
        assertFalse(picker.isShown)

        // The popup notices the touch first, and the button then gets the tap.
        picker.tap()
        picker.dismiss()
        time += 80
        picker.tap()
        assertFalse(picker.isShown)
        time += 80
        picker.tap()
        assertTrue(picker.isShown)

        // A touch elsewhere, and later a tap.
        picker.dismiss()
        assertFalse(picker.isShown)
        time += 1_000
        picker.tap()
        assertTrue(picker.isShown)
        assertEquals(emptyList<String>(), voice.calls + video.calls)
    }

    @Test
    fun hintsTellAboutTheOneButton() {
        picker()
        assertTrue("slide up" in voice.holdHint)
        assertEquals(voice.holdHint, video.holdHint)
    }
}
