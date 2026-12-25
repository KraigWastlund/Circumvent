package com.ktw.circumvent

import com.ktw.circumvent.data.VoiceMic
import com.ktw.circumvent.data.VoiceRecorder
import com.ktw.circumvent.data.VoiceRecorder.Phase
import com.ktw.circumvent.data.VoiceRecorder.Result
import com.ktw.circumvent.data.VoiceRecording
import com.ktw.circumvent.ui.VoiceControls
import com.ktw.circumvent.util.VoiceWaveform
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

@OptIn(ExperimentalCoroutinesApi::class)
class VoiceRecordingTest {
    @get:Rule
    val folder = TemporaryFolder()

    private class FakeMic : VoiceMic {
        override var listener: VoiceMic.Listener? = null
        var isAllowed = true
        var isComplete = true
        var isRunning = false

        override fun start(file: File): Boolean {
            if (isAllowed) file.writeText("sound")
            isRunning = isAllowed
            return isAllowed
        }

        override fun pause() {
            isRunning = false
        }

        override fun resume(): Boolean {
            isRunning = isAllowed
            return isAllowed
        }

        override fun amplitude() = 32767

        override fun stop(): Boolean {
            isRunning = false
            return isComplete
        }
    }

    private val mic = FakeMic()
    private val active = mutableListOf<Boolean>()
    private val files get() = folder.root.listFiles().orEmpty().toList()

    private fun TestScope.recorder() =
        VoiceRecorder(mic, folder.root, backgroundScope, now = { currentTime }, onActiveChange = { active += it })

    @Test
    fun recordsWithTimeAndWaveform() = runTest {
        val recorder = recorder()
        assertTrue(recorder.start(held = false))
        advanceTimeBy(3_001)
        assertEquals(3.0, recorder.elapsedSeconds, 0.06)
        assertTrue(recorder.liveLevels.isNotEmpty())
        val recording = (recorder.finish() as Result.Recorded).recording
        assertEquals(3.0, recording.durationSeconds, 0.06)
        assertEquals(5L, recording.sizeBytes)
        assertEquals("c".repeat(48), recording.waveform)
        assertTrue(recording.file.name.endsWith(".m4a"))
        assertTrue(recording.file.exists())
        assertEquals(Phase.Idle, recorder.phase)
        assertEquals(listOf(true, false), active)
    }

    @Test
    fun shortFailedAndCancelledRecordingsAreDeleted() = runTest {
        val recorder = recorder()
        recorder.start(held = false)
        advanceTimeBy(300)
        assertEquals(Result.TooShort, recorder.finish())

        recorder.start(held = false)
        advanceTimeBy(2_000)
        mic.isComplete = false
        assertEquals(Result.Failed, recorder.finish())

        recorder.start(held = false)
        advanceTimeBy(2_000)
        recorder.cancel()
        assertFalse(recorder.isActive)
        assertEquals(emptyList<File>(), files)
    }

    @Test
    fun cannotStartDuringACall() = runTest {
        mic.isAllowed = false
        val recorder = recorder()
        assertFalse(recorder.start(held = true))
        assertFalse(recorder.isActive)
        assertEquals(emptyList<File>(), files)
        assertEquals(listOf(true, false), active)
    }

    @Test
    fun aCallPausesAndTheRestCanBeAdded() = runTest {
        val recorder = recorder()
        recorder.start(held = false)
        advanceTimeBy(2_001)
        mic.listener!!.onInterrupted()
        assertEquals(Phase.Paused("Recording paused"), recorder.phase)
        assertFalse(mic.isRunning)
        advanceTimeBy(60_000)
        assertEquals(2.0, recorder.elapsedSeconds, 0.06)

        mic.isAllowed = false
        recorder.resume()
        assertTrue(recorder.phase is Phase.Paused)
        mic.isAllowed = true
        recorder.resume()
        assertEquals(Phase.Recording, recorder.phase)
        advanceTimeBy(1_001)
        assertEquals(3.0, (recorder.finish() as Result.Recorded).recording.durationSeconds, 0.06)
    }

    @Test
    fun stopsAtTenMinutes() = runTest {
        val recorder = recorder()
        recorder.start(held = false)
        advanceTimeBy(11 * 60_000)
        assertEquals(Phase.Paused("Maximum length reached"), recorder.phase)
        assertEquals(600.0, recorder.elapsedSeconds, 0.1)
        assertFalse(recorder.canResume)
        assertTrue(recorder.finish() is Result.Recorded)
    }

    // Holding the microphone

    private val recorded = mutableListOf<VoiceRecording>()

    private fun TestScope.controls(isLiveMode: Boolean = true) = VoiceControls(recorder(), isLiveMode).apply {
        hasPermission = { true }
        onRecorded = { recorded += it }
    }

    @Test
    fun liftingSendsAndSlidingCancels() = runTest {
        val controls = controls()
        controls.start(held = true)
        advanceTimeBy(1_000)
        controls.slide(50f, 100f)
        controls.release()
        assertEquals(1, recorded.size)

        controls.start(held = true)
        assertEquals(0f, controls.slid)
        advanceTimeBy(1_000)
        controls.slide(100f, 100f)
        assertFalse(controls.recorder.isActive)
        assertEquals("Recording cancelled", controls.hint)
        controls.release()
        assertEquals(1, recorded.size)
    }

    @Test
    fun aCallWhileHoldingWaitsForSend() = runTest {
        val controls = controls()
        controls.start(held = true)
        advanceTimeBy(1_000)
        mic.listener!!.onInterrupted()
        controls.release()
        assertTrue(recorded.isEmpty())
        assertTrue(controls.recorder.phase is Phase.Paused)
        controls.send()
        assertEquals(1, recorded.size)

        controls.start(held = true)
        advanceTimeBy(1_000)
        controls.loseTouch()
        assertTrue(controls.recorder.phase is Phase.Paused)
    }

    @Test
    fun aQuickTapSaysToHold() = runTest {
        val controls = controls()
        controls.start(held = true)
        controls.release()
        assertTrue(recorded.isEmpty())
        assertEquals("Hold the mic to record, release to send.", controls.hint)
    }

    @Test
    fun asksForTheMicrophone() = runTest {
        val controls = controls(isLiveMode = false)
        var asked = 0
        controls.hasPermission = { false }
        controls.askPermission = { asked++ }
        controls.start(held = false)
        assertEquals(1, asked)
        controls.onPermissionAnswer(false)
        assertTrue(controls.needsPermission)
        assertFalse(controls.recorder.isActive)
        controls.hasPermission = { true }
        controls.onPermissionAnswer(true)
        assertTrue(controls.recorder.isActive)
        assertNull(controls.hint)
    }

    // Waveform

    @Test
    fun levelsGoFromQuietToLoud() {
        assertEquals(0f, VoiceWaveform.level(0))
        assertEquals(0f, VoiceWaveform.level(20))
        assertEquals(0.8f, VoiceWaveform.level(32767), 0.001f)
        assertTrue(VoiceWaveform.level(3000) in 0.3f..0.6f)
    }

    @Test
    fun waveformKeepsTheLoudestAndRoundTrips() {
        assertEquals(listOf(0.5f, 0.9f), VoiceWaveform.downsample(listOf(0.1f, 0.5f, 0.9f, 0f), 2))
        assertEquals(listOf(0.1f), VoiceWaveform.downsample(listOf(0.1f), 2))
        assertEquals("08f", VoiceWaveform.encode(listOf(-1f, 0.5f, 2f)))
        assertEquals(listOf(0f, 1f), VoiceWaveform.decode(VoiceWaveform.encode(listOf(0f, 1f))))
    }
}
