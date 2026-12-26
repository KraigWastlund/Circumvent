package com.ktw.circumvent

import com.google.firebase.Timestamp
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.VoiceFiles
import com.ktw.circumvent.data.VoicePlayer
import com.ktw.circumvent.data.VoiceSettings
import com.ktw.circumvent.data.VoiceSound
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.VoicePlaybackRate
import com.ktw.circumvent.util.VoiceWaveform
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class VoicePlaybackTest {
    @get:Rule
    val folder = TemporaryFolder()

    private fun voice(id: String, sender: String = "bob", path: String? = "$id.m4a") =
        Message(id, "chat", sender, MessageType.AUDIO, mediaPath = path, durationSeconds = 10.0, createdAtEpochMs = 1)

    private fun text(id: String) = Message(id, "chat", "bob", MessageType.TEXT, text = "Hi", createdAtEpochMs = 1)

    // Waveform

    @Test
    fun waveformDecodesHexDigits() {
        assertEquals(listOf(0f, 1f, 10 / 15f, 1f), VoiceWaveform.decode("0faF"))
        assertEquals(128, VoiceWaveform.decode("8".repeat(128)).size)
    }

    @Test
    fun badWaveformsAreEmpty() {
        listOf(null, "", "0g", "1 2", "٣", "8".repeat(129)).forEach {
            assertEquals(it, emptyList<Float>(), VoiceWaveform.decode(it))
        }
    }

    @Test
    fun waveformFitsTheBars() {
        assertEquals(listOf(0.1f, 0.1f, 0.9f, 0.9f), VoiceWaveform.resample(listOf(0.1f, 0.9f), 4))
        assertEquals(listOf(0.1f, 0.3f), VoiceWaveform.resample(listOf(0.1f, 0.2f, 0.3f, 0.4f), 2))
        assertEquals(listOf(0f, 0f), VoiceWaveform.resample(emptyList(), 2))
        assertEquals(emptyList<Float>(), VoiceWaveform.resample(listOf(1f), 0))
    }

    @Test
    fun speedsGoRound() {
        assertEquals(VoicePlaybackRate.FAST, VoicePlaybackRate.NORMAL.next)
        assertEquals(VoicePlaybackRate.NORMAL, VoicePlaybackRate.FASTEST.next)
        assertEquals(VoicePlaybackRate.FASTEST, VoicePlaybackRate.of(2f))
        assertEquals(VoicePlaybackRate.NORMAL, VoicePlaybackRate.of(3f))
    }

    @Test
    fun mapsAnIPhoneVoiceMessage() {
        val data = mapOf(
            "senderId" to "bob",
            "type" to "audio",
            "mediaPath" to "chats/chat/media/bob/m.m4a",
            "contentType" to "audio/mp4",
            "durationSeconds" to 3.5,
            "waveform" to "0f",
            "createdAt" to Timestamp(1, 0),
        )
        val message = FirestoreMapper.message("m", "chat", data)!!
        assertTrue(message.isVoice)
        assertEquals("0f", message.waveform)
        assertEquals(3.5, message.durationSeconds!!, 0.0)
        assertFalse(FirestoreMapper.message("m", "chat", data - "mediaPath")!!.isVoice)
    }

    // Player

    private class FakeSound : VoiceSound {
        override var listener: VoiceSound.Listener? = null
        override var positionSeconds = 0.0
        var loaded: File? = null
        var isPlaying = false
        var isAllowed = true
        var releases = 0
        var lastRate: VoicePlaybackRate? = null

        override fun load(file: File) {
            loaded = file
            isPlaying = false
            positionSeconds = 0.0
        }

        override fun play(rate: VoicePlaybackRate): Boolean {
            lastRate = rate
            isPlaying = isAllowed
            return isAllowed
        }

        override fun pause() {
            isPlaying = false
        }

        override fun seek(seconds: Double) {
            positionSeconds = seconds
        }

        override fun setRate(rate: VoicePlaybackRate) {
            lastRate = rate
        }

        override fun release() {
            loaded = null
            isPlaying = false
            releases++
        }
    }

    private class FakeSettings : VoiceSettings {
        override var rate = VoicePlaybackRate.NORMAL
        override var isLiveMode = false
        val played = mutableMapOf<String, List<String>>()
        override fun playedIds(uid: String) = played[uid].orEmpty()
        override fun savePlayedIds(uid: String, ids: List<String>) {
            played[uid] = ids
        }
    }

    private val sound = FakeSound()
    private val settings = FakeSettings()
    private val downloads = mutableListOf<String>()
    private var onDownload: suspend () -> Unit = {}
    private var now = 100_000L

    private fun TestScope.player(vararg messages: Message): VoicePlayer {
        val files = VoiceFiles(folder.root, StandardTestDispatcher(testScheduler)) { path, file ->
            downloads += path
            onDownload()
            file.writeText("sound")
        }
        return VoicePlayer(sound, files, settings, backgroundScope, now = { now }, savePlayed = { message, uid ->
            reported += "$uid ${message.id}"
            onReport()
        }).apply {
            setThread("chat", messages.toList(), "me")
        }
    }

    private val reported = mutableListOf<String>()
    private var onReport: suspend () -> Unit = {}

    private fun TestScope.becomeReady(seconds: Double = 10.0) {
        runCurrent()
        sound.listener!!.onReady(seconds)
        runCurrent()
    }

    @Test
    fun playsPausesAndGoesOn() = runTest {
        val a = voice("a")
        val player = player(a)
        player.togglePlay(a)
        assertTrue(player.isLoading)
        assertEquals(listOf("a"), settings.played["me"])
        becomeReady(20.0)
        assertTrue(player.isPlaying)
        assertEquals(20.0, player.durationSeconds, 0.0)

        sound.positionSeconds = 5.0
        advanceTimeBy(60)
        assertEquals(0.25f, player.progress)

        player.togglePlay(a)
        assertFalse(sound.isPlaying)
        player.togglePlay(a)
        assertTrue(sound.isPlaying)
        assertEquals("a", player.currentId)
    }

    @Test
    fun tellsTheSenderOnceItPlays() = runTest {
        val a = voice("a")
        val mine = voice("mine", "me")
        val known = voice("known").copy(playedAtEpochMs = mapOf("me" to 5L))
        val player = player(a, mine, known)
        player.togglePlay(a)
        runCurrent()
        // Still loading.
        assertEquals(emptyList<String>(), reported)
        becomeReady()
        assertEquals(listOf("me a"), reported)
        player.togglePlay(a)
        player.togglePlay(a)
        player.stop()
        player.togglePlay(a)
        becomeReady()
        for (other in listOf(mine, known)) {
            player.togglePlay(other)
            becomeReady()
            assertTrue(player.isPlaying)
        }
        assertEquals(listOf("me a"), reported)
    }

    @Test
    fun tellsTheSenderLaterWhenItFailed() = runTest {
        val a = voice("a")
        val player = player(a)
        sound.isAllowed = false
        player.togglePlay(a)
        becomeReady()
        assertEquals(emptyList<String>(), reported)

        sound.isAllowed = true
        onReport = { throw IOException("refused") }
        player.togglePlay(a)
        becomeReady()
        assertTrue(player.isPlaying)
        onReport = {}
        player.stop()
        player.togglePlay(a)
        becomeReady()
        assertEquals(listOf("me a", "me a"), reported)
    }

    @Test
    fun mapsWhoPlayedIt() {
        val data = mapOf(
            "senderId" to "bob",
            "type" to "audio",
            "mediaPath" to "chats/chat/media/bob/m.m4a",
            "playedBy" to mapOf("me" to Timestamp(2, 0)),
            "createdAt" to Timestamp(1, 0),
        )
        assertEquals(mapOf("me" to 2_000L), FirestoreMapper.message("m", "chat", data)!!.playedAtEpochMs)
        val text = data - "mediaPath" + mapOf("type" to "text", "text" to "Hi")
        assertTrue(FirestoreMapper.message("m", "chat", text)!!.playedAtEpochMs.isEmpty())
    }

    @Test
    fun endingStopsWithoutPlayingAnother() = runTest {
        val a = voice("a")
        val messages = listOf(a, voice("mine", "me"), voice("b"))
        val player = player(*messages.toTypedArray())
        player.togglePlay(a)
        becomeReady()
        val releases = sound.releases
        sound.listener!!.onEnded()
        runCurrent()
        assertNull(player.currentId)
        assertFalse(sound.isPlaying)
        assertEquals(releases + 1, sound.releases)
        assertEquals(setOf("a"), player.playedIds)

        // Nor when the chat's messages change afterwards, also in Live Mode.
        player.setThread("chat", messages + text("t"), "me", playNew = true)
        assertNull(player.currentId)
        assertEquals(listOf("a.m4a"), downloads)
    }

    @Test
    fun tappingTheWaveformStartsThere() = runTest {
        val a = voice("a")
        val player = player(a)
        player.seek(a, 0.2f)
        // Moved again while still downloading.
        player.seek(a, 0.5f)
        becomeReady()
        assertEquals(5.0, sound.positionSeconds, 0.001)
        player.seek(a, 0.8f)
        assertEquals(8.0, sound.positionSeconds, 0.001)
        assertTrue(player.isPlaying)
    }

    @Test
    fun draggingToTheEndWhilePausedWaitsForPlay() = runTest {
        val a = voice("a")
        val player = player(a, voice("b"))
        player.togglePlay(a)
        becomeReady()
        player.pause()
        player.seek(a, 1f)
        sound.listener!!.onEnded()
        assertEquals("a", player.currentId)
        player.togglePlay(a)
        assertNull(player.currentId)
    }

    @Test
    fun interruptionsPauseAndDropDownloads() = runTest {
        val a = voice("a")
        val player = player(a)
        player.togglePlay(a)
        becomeReady()
        sound.listener!!.onInterrupted()
        assertFalse(player.isPlaying)
        assertEquals("a", player.currentId)

        val b = voice("b")
        onDownload = { CompletableDeferred<Unit>().await() }
        player.togglePlay(b)
        runCurrent()
        player.interrupt()
        assertNull(player.currentId)
        assertNull(sound.loaded)
    }

    @Test
    fun leavingTheChatStops() = runTest {
        val a = voice("a")
        val player = player(a, voice("b"))
        player.togglePlay(a)
        becomeReady()
        // Another chat opened on top before this one closed.
        player.setThread("other", emptyList(), "me")
        player.leaveThread("chat")
        assertNull(player.currentId)
        assertFalse(sound.isPlaying)
    }

    @Test
    fun failuresShowBrieflyAndCanBeTriedAgain() = runTest {
        val a = voice("a")
        val player = player(a)
        onDownload = { throw IOException("offline") }
        player.togglePlay(a)
        runCurrent()
        assertEquals("a", player.failedId)
        assertNull(player.currentId)
        advanceTimeBy(3_100)
        assertNull(player.failedId)

        // A damaged file is downloaded again.
        onDownload = {}
        player.togglePlay(a)
        runCurrent()
        sound.listener!!.onFailed()
        runCurrent()
        assertEquals("a", player.failedId)
        player.togglePlay(a)
        becomeReady()
        assertTrue(player.isPlaying)
        assertEquals(3, downloads.size)

        // Now it's on the phone.
        player.stop()
        player.togglePlay(a)
        becomeReady()
        assertEquals(3, downloads.size)
    }

    @Test
    fun notAllowedDuringACall() = runTest {
        val a = voice("a")
        val player = player(a)
        sound.isAllowed = false
        player.togglePlay(a)
        becomeReady()
        assertFalse(player.isPlaying)
        assertEquals("a", player.failedId)
    }

    @Test
    fun deletingStopsAndRemovesTheFile() = runTest {
        val a = voice("a")
        val player = player(a)
        player.togglePlay(a)
        becomeReady()
        assertTrue(File(folder.root, "chat/a.m4a").exists())
        player.setThread("chat", listOf(voice("a", path = null)), "me")
        runCurrent()
        assertNull(player.currentId)
        assertFalse(File(folder.root, "chat/a.m4a").exists())
    }

    @Test
    fun liveModePlaysOnlyWhatComesInWhileViewing() = runTest {
        val old = voice("old")
        fun new(id: String, sender: String = "bob") = voice(id, sender).copy(createdAtEpochMs = now)
        val player = player()
        // Loading the chat.
        player.setThread("chat", listOf(old), "me", playNew = true)
        assertNull(player.currentId)
        player.setThread("chat", listOf(old, new("mine", "me")), "me", playNew = true)
        assertNull(player.currentId)
        player.setThread("chat", listOf(old, new("a")), "me", playNew = false)
        player.setThread("chat", listOf(old, new("a")), "me", playNew = true)
        assertNull(player.currentId)

        player.setThread("chat", listOf(old, new("a"), new("b")), "me", playNew = true)
        assertEquals("b", player.currentId)
        // Doesn't cut off what is playing.
        player.setThread("chat", listOf(old, new("a"), new("b"), new("c")), "me", playNew = true)
        assertEquals("b", player.currentId)
        player.stop()

        // Came in while the app was away.
        val missed = new("missed")
        now += 60_000
        player.returnToThread()
        player.setThread("chat", listOf(old, missed), "me", playNew = true)
        assertNull(player.currentId)
    }

    @Test
    fun ownRecordingPlaysWithoutDownloading() = runTest {
        val files = VoiceFiles(folder.root, StandardTestDispatcher(testScheduler)) { path, _ -> downloads += path }
        val recording = folder.newFile("recording.m4a").apply { writeText("mine") }
        files.add("chat", "a", recording)
        assertEquals("mine", files.get(voice("a")).readText())
        assertTrue(downloads.isEmpty())
        // Already discarded: it is downloaded when played instead.
        files.add("chat", "b", File(folder.root, "gone.m4a"))
        assertFalse(File(folder.root, "chat/b.m4a").exists())
    }

    @Test
    fun nothingPlaysWhileRecording() = runTest {
        val a = voice("a")
        val player = player(a)
        player.togglePlay(a)
        becomeReady()
        player.isRecording = true
        assertNull(player.currentId)
        player.togglePlay(a)
        assertNull(player.currentId)
        player.isRecording = false
        player.togglePlay(a)
        assertEquals("a", player.currentId)
    }

    @Test
    fun rateIsKept() = runTest {
        val a = voice("a")
        val player = player(a)
        player.cycleRate()
        assertEquals(VoicePlaybackRate.FAST, settings.rate)
        player.togglePlay(a)
        becomeReady()
        assertEquals(VoicePlaybackRate.FAST, sound.lastRate)
    }

    @Test
    fun remembersOnlyTheLastPlayed() = runTest {
        settings.played["me"] = List(VoicePlayer.MAX_PLAYED) { "old$it" }
        val a = voice("a")
        player(a).togglePlay(a)
        val saved = settings.played.getValue("me")
        assertEquals(VoicePlayer.MAX_PLAYED, saved.size)
        assertEquals("old1", saved.first())
        assertEquals("a", saved.last())
    }
}
