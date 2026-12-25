package com.ktw.circumvent

import com.ktw.circumvent.data.CameraFiles
import com.ktw.circumvent.data.ClipCamera
import com.ktw.circumvent.data.VideoClipRecorder
import com.ktw.circumvent.data.VideoClipRecorder.Phase
import com.ktw.circumvent.ui.VideoClipControls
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
class VideoClipTest {
    @get:Rule
    val folder = TemporaryFolder()

    private class FakeCamera : ClipCamera {
        lateinit var listener: ClipCamera.Listener
        var isAllowed = true
        var withSound: Boolean? = null
        var isOn = false
        var stops = 0

        override fun open(file: File, withSound: Boolean, listener: ClipCamera.Listener): ClipCamera.Session? {
            if (!isAllowed) return null
            file.writeText("video")
            this.listener = listener
            this.withSound = withSound
            isOn = true
            return object : ClipCamera.Session {
                override fun stop() {
                    stops++
                }

                override fun discard() {
                    isOn = false
                }
            }
        }

        fun record(seconds: Double) {
            listener.onStarted()
            listener.onProgress(seconds)
        }
    }

    private val camera = FakeCamera()
    private val active = mutableListOf<Boolean>()
    private val sent = mutableListOf<String>()
    private val errors = mutableListOf<String>()
    private val files by lazy { CameraFiles(folder.root) }
    private val left get() = folder.root.listFiles().orEmpty().map { it.path }

    private fun TestScope.controls(isLiveMode: Boolean = true) = VideoClipControls(
        VideoClipRecorder(
            camera,
            files,
            sourceOf = { it.path },
            backgroundScope,
            now = { currentTime },
            onActiveChange = { active += it },
        ),
        isLiveMode,
    ).apply {
        hasAsked = { true }
        hasMicrophone = { true }
        onRecorded = { sent += it }
        onError = { errors += it }
    }

    @Test
    fun liftingSends() = runTest {
        val controls = controls()
        controls.start(held = true)
        assertEquals(Phase.STARTING, controls.recorder.phase)
        assertEquals(true, camera.withSound)
        camera.record(2.0)
        controls.slide(50f, 100f)
        controls.release()
        assertEquals(1, camera.stops)
        assertEquals(Phase.FINISHING, controls.recorder.phase)
        assertEquals(listOf(true, false), active)

        // Leaving the chat, or a call, no longer stops it. Another one has to wait.
        controls.recorder.cancel()
        controls.recorder.interrupt()
        files.deleteLeftovers(waiting = null)
        controls.start(held = true)
        camera.listener.onFinished(isComplete = true)
        assertEquals(left, sent)
        assertEquals(1, sent.size)
        assertEquals(Phase.IDLE, controls.recorder.phase)
        assertEquals(emptyList<String>(), errors)
    }

    @Test
    fun slidingCancels() = runTest {
        val controls = controls()
        controls.start(held = true)
        camera.record(2.0)
        controls.slide(100f, 100f)
        assertFalse(camera.isOn)
        assertEquals("Recording cancelled", controls.hint)
        controls.release()
        assertEquals(0, camera.stops)
        assertEquals(emptyList<String>(), sent + left)
        assertEquals(listOf(true, false), active)
    }

    @Test
    fun waitsForSendAtTheMaximumLengthWhileHeld() = runTest {
        val controls = controls()
        var vibrations = 0
        controls.vibrate = { vibrations++ }
        controls.start(held = true)
        recordAll()
        assertEquals(Phase.READY, controls.recorder.phase)
        assertFalse(controls.isHeld)
        assertEquals(2, vibrations)

        // The finger that is still down does nothing any more, however it leaves.
        controls.slide(100f, 100f)
        controls.release()
        controls.loseTouch()
        assertEquals(Phase.READY, controls.recorder.phase)
        assertNull(controls.hint)
        assertEquals(emptyList<String>(), sent)
        assertEquals(1, left.size)

        controls.send()
        assertEquals(left, sent)
        assertEquals(1, sent.size)
        assertEquals(Phase.IDLE, controls.recorder.phase)
        assertEquals(listOf(true, false), active)
    }

    @Test
    fun liftingJustBeforeTheVideoIsFinishedStillSends() = runTest {
        val controls = controls()
        controls.start(held = true)
        camera.record(4.9)
        controls.release()
        camera.listener.onFinished(isComplete = true)
        assertEquals(1, sent.size)
        assertEquals(Phase.IDLE, controls.recorder.phase)
    }

    @Test
    fun tapsAndShortHoldsSendNothing() = runTest {
        val controls = controls()
        controls.tap()
        assertEquals("Hold the video button to record, release to send.", controls.hint)
        assertFalse(camera.isOn)

        // Lifted before the camera was ready, and just after.
        controls.start(held = true)
        assertNull(controls.hint)
        controls.release()
        assertFalse(camera.isOn)
        controls.start(held = true)
        camera.record(0.3)
        controls.release()
        assertFalse(camera.isOn)
        assertEquals("Hold the video button to record, release to send.", controls.hint)
        assertEquals(emptyList<String>(), sent + left)
    }

    @Test
    fun interruptionsDiscard() = runTest {
        val controls = controls()
        controls.start(held = true)
        camera.record(2.0)
        camera.listener.onInterrupted()
        assertFalse(camera.isOn)
        assertEquals("Recording stopped. Nothing was sent.", controls.hint)

        controls.start(held = true)
        camera.record(2.0)
        controls.loseTouch()
        assertFalse(camera.isOn)
        assertEquals(emptyList<String>(), sent + left)
    }

    @Test
    fun problemsAreToldAndLeaveNothing() = runTest {
        val controls = controls()
        camera.isAllowed = false
        controls.start(held = true)
        assertEquals(1, errors.size)

        camera.isAllowed = true
        controls.start(held = true)
        camera.record(2.0)
        camera.listener.onFinished(isComplete = false)
        assertEquals(2, errors.size)

        // The camera never starts.
        controls.start(held = true)
        advanceTimeBy(7_000)
        assertEquals(3, errors.size)
        assertFalse(camera.isOn)
        assertEquals(Phase.IDLE, controls.recorder.phase)
        assertEquals(emptyList<String>(), sent + left)
        assertEquals(List(3) { listOf(true, false) }.flatten(), active)
    }

    @Test
    fun asksForCameraAndMicrophone() = runTest {
        val controls = controls()
        var asked = 0
        controls.hasAsked = { false }
        controls.askPermissions = { asked++ }
        controls.tap()
        controls.onPermissionAnswer(hasCamera = false)
        assertTrue(controls.needsPermission)
        controls.start(held = true)
        assertEquals(2, asked)
        assertFalse(camera.isOn)

        // Without the microphone it records without sound.
        controls.hasAsked = { true }
        controls.hasMicrophone = { false }
        controls.onPermissionAnswer(hasCamera = true)
        assertTrue(controls.hint!!.startsWith("Videos will have no sound."))
        controls.start(held = true)
        assertEquals(false, camera.withSound)
    }

    /** Records up to the maximum length. */
    private fun recordAll() {
        camera.record(5.0)
        camera.listener.onFinished(isComplete = true)
    }

    @Test
    fun withoutLiveModeItWaitsForSendAtTheMaximumLength() = runTest {
        val controls = controls(isLiveMode = false)
        controls.start(held = false)
        recordAll()
        assertEquals(Phase.READY, controls.recorder.phase)
        assertTrue(controls.recorder.isActive)
        assertEquals(emptyList<String>(), sent)

        // Nothing is stalled, and it isn't recording any more, so leaving the app keeps it.
        advanceTimeBy(20_000)
        controls.recorder.interrupt()
        assertEquals(Phase.READY, controls.recorder.phase)
        assertEquals(1, left.size)

        controls.send()
        assertEquals(left, sent)
        assertEquals(Phase.IDLE, controls.recorder.phase)
        assertEquals(listOf(true, false), active)
        assertEquals(emptyList<String>(), errors)
    }

    @Test
    fun aFinishedVideoCanBeCancelled() = runTest {
        for (isLiveMode in listOf(false, true)) {
            active.clear()
            val controls = controls(isLiveMode)
            controls.start(held = isLiveMode)
            recordAll()
            controls.recorder.cancel()
            controls.release()
            assertEquals(emptyList<String>(), sent + left)
            assertEquals(Phase.IDLE, controls.recorder.phase)
            assertEquals(listOf(true, false), active)
        }
    }

    @Test
    fun withoutLiveModePermissionStartsIt() = runTest {
        val controls = controls(isLiveMode = false)
        controls.hasAsked = { false }
        controls.start(held = false)
        assertFalse(camera.isOn)
        controls.hasAsked = { true }
        controls.onPermissionAnswer(hasCamera = true)
        assertTrue(camera.isOn)
        assertNull(controls.hint)
    }

    @Test
    fun talkBackTapsAndSends() = runTest {
        val controls = controls()
        controls.hasAsked = { false }
        controls.start(held = false)
        controls.hasAsked = { true }
        controls.onPermissionAnswer(hasCamera = true)
        assertTrue(camera.isOn)
        assertFalse(controls.recorder.isHeld)
        camera.record(2.0)
        controls.send()
        camera.listener.onFinished(isComplete = true)
        assertEquals(1, sent.size)
    }
}
