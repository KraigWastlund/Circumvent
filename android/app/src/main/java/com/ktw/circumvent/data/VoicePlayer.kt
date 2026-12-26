package com.ktw.circumvent.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.firebase.FirebaseApp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.util.VoicePlaybackRate
import com.ktw.circumvent.util.VoiceQueue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File

/** Makes the sound for [VoicePlayer]. */
interface VoiceSound {
    interface Listener {
        /** The loaded file can play. */
        fun onReady(durationSeconds: Double)
        fun onEnded()
        fun onFailed()

        /** A call, another app's sound, or headphones that were unplugged. */
        fun onInterrupted()
    }

    var listener: Listener?
    val positionSeconds: Double

    /** Gets [file] ready without playing it. Replaces the file before it. */
    fun load(file: File)

    /** False when the phone won't let us play now, for example during a call. */
    fun play(rate: VoicePlaybackRate): Boolean
    fun pause()
    fun seek(seconds: Double)
    fun setRate(rate: VoicePlaybackRate)

    /** Stops, and lets go of the speaker or earpiece. */
    fun release()
}

/**
 * Plays one voice message at a time for the whole app, like `VoicePlayer.swift` on the iPhone.
 * When one ends, playback stops; it never goes on to another one (#177). Use it on the main thread.
 */
class VoicePlayer(
    private val sound: VoiceSound,
    private val files: VoiceFiles,
    private val settings: VoiceSettings,
    private val scope: CoroutineScope,
    private val now: () -> Long = System::currentTimeMillis,
    /** Tells the sender that this person played their message. */
    private val savePlayed: suspend (Message, String) -> Unit = { _, _ -> },
) : VoiceSound.Listener {
    /** The message that is playing, paused or loading. */
    var currentId by mutableStateOf<String?>(null)
        private set
    var isPlaying by mutableStateOf(false)
        private set
    var isLoading by mutableStateOf(false)
        private set

    /** How far the current message is, 0...1. */
    var progress by mutableFloatStateOf(0f)
        private set

    /** Length of the current message; 0 when not known yet. */
    var durationSeconds by mutableStateOf(0.0)
        private set
    var rate by mutableStateOf(settings.rate)
        private set
    var playedIds by mutableStateOf(emptySet<String>())
        private set

    /** The message that couldn't be played, for a few seconds. */
    var failedId by mutableStateOf<String?>(null)
        private set

    /** Set by [VoiceRecorder]; nothing plays while recording. */
    var isRecording = false
        set(value) {
            field = value
            if (value) stop()
        }

    private var current: Message? = null

    /** Told their senders since the app started, so that playing again doesn't do it again. */
    private val reportedIds = mutableSetOf<String>()

    /** Reached the end while paused, by dragging. */
    private var isAtEnd = false
    private var loadJob: Job? = null
    private var progressJob: Job? = null

    private var threadChatId: String? = null
    private var threadMessages: List<Message> = emptyList()
    private var uid = ""

    /** When the open chat last came on the screen. */
    private var viewingSince = 0L

    init {
        sound.listener = this
    }

    /** The open chat's messages, each time they change. With [playNew], a voice message that just came in plays. */
    fun setThread(chatId: String, messages: List<Message>, currentUid: String, playNew: Boolean = false) {
        if (threadChatId != chatId) {
            viewingSince = now()
            threadMessages = emptyList()
        }
        val old = threadMessages
        threadChatId = chatId
        threadMessages = messages
        if (uid != currentUid) {
            uid = currentUid
            playedIds = settings.playedIds(currentUid).toSet()
        }
        // Deleted for everyone while it was loaded.
        if (messages.any { it.id == currentId && !it.isVoice }) stop()
        scope.launch { files.removeDeleted(chatId, messages) }
        if (playNew && currentId == null) {
            VoiceQueue.newArrival(old, messages, viewingSince, uid, playedIds)?.let { play(it) }
        }
    }

    /** The app is back on the screen. What came in meanwhile doesn't play by itself. */
    fun returnToThread() {
        viewingSince = now()
    }

    /** The chat closed. */
    fun leaveThread(chatId: String) {
        if (current?.chatId == chatId) stop()
        if (threadChatId == chatId) {
            threadChatId = null
            threadMessages = emptyList()
        }
    }

    fun togglePlay(message: Message) {
        when {
            currentId != message.id -> play(message)
            isPlaying -> pause()
            else -> resume()
        }
    }

    /** Moves to [fraction] of [message], and starts it there if it isn't the current one. */
    fun seek(message: Message, fraction: Float) {
        val target = fraction.coerceIn(0f, 1f)
        if (currentId != message.id) {
            play(message, target)
            return
        }
        progress = target
        // While loading, it starts from there once it's ready.
        if (!isLoading) {
            isAtEnd = false
            sound.seek(target * durationSeconds)
        }
    }

    fun pause() {
        if (!isPlaying) return
        updateProgress()
        isPlaying = false
        progressJob?.cancel()
        sound.pause()
    }

    /** The app left the screen, or something else needs the sound. Doesn't go on by itself later. */
    fun interrupt() {
        if (isLoading) stop() else pause()
    }

    fun cycleRate() {
        rate = rate.next
        settings.rate = rate
        sound.setRate(rate)
    }

    fun stop() {
        loadJob?.cancel()
        progressJob?.cancel()
        current = null
        currentId = null
        isPlaying = false
        isLoading = false
        isAtEnd = false
        progress = 0f
        durationSeconds = 0.0
        sound.release()
    }

    private fun play(message: Message, fraction: Float = 0f) {
        if (!message.isVoice || isRecording) return
        stop()
        current = message
        currentId = message.id
        failedId = null
        durationSeconds = message.durationSeconds ?: 0.0
        progress = fraction
        isLoading = true
        markPlayed(message.id)
        loadJob = scope.launch {
            val file = try {
                files.get(message)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                fail()
                return@launch
            }
            sound.load(file)
        }
    }

    private fun resume() {
        if (current == null || isLoading || isPlaying || isRecording) return
        if (isAtEnd) {
            stop()
            return
        }
        if (!sound.play(rate)) return
        isPlaying = true
        reportPlayed()
        progressJob = scope.launch {
            while (isActive) {
                delay(50)
                updateProgress()
            }
        }
    }

    private fun updateProgress() {
        if (durationSeconds > 0) progress = (sound.positionSeconds / durationSeconds).toFloat().coerceIn(0f, 1f)
    }

    private fun fail() {
        val id = currentId
        stop()
        failedId = id
        scope.launch {
            delay(3_000)
            if (failedId == id) failedId = null
        }
    }

    private fun markPlayed(id: String) {
        if (uid.isEmpty() || id in playedIds) return
        val ids = (playedIds + id).toList().takeLast(MAX_PLAYED)
        playedIds = ids.toSet()
        settings.savePlayedIds(uid, ids)
    }

    /** Only once there is sound: a download that failed was not heard. */
    private fun reportPlayed() {
        val reader = uid
        val id = currentId ?: return
        // The open chat's copy is newer than the one that was tapped.
        val message = threadMessages.firstOrNull { it.id == id } ?: current ?: return
        if (reader.isEmpty() || message.senderId == reader || reader in message.playedAtEpochMs) return
        val key = "$reader/$id"
        if (!reportedIds.add(key)) return
        scope.launch {
            try {
                savePlayed(message, reader)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                // The next time it plays tries again.
                reportedIds.remove(key)
            }
        }
    }

    override fun onReady(durationSeconds: Double) {
        if (!isLoading) return
        isLoading = false
        if (durationSeconds > 0) this.durationSeconds = durationSeconds
        // Just before the end, so that it still ends by playing.
        if (progress > 0) sound.seek(progress.coerceAtMost(0.999f) * this.durationSeconds)
        resume()
        if (!isPlaying) fail()
    }

    override fun onEnded() {
        if (isPlaying) stop() else isAtEnd = true
    }

    override fun onFailed() {
        val broken = current ?: return
        fail()
        // It may be damaged; the next try downloads it again.
        scope.launch { files.remove(broken.chatId, broken.id) }
    }

    override fun onInterrupted() = interrupt()

    companion object {
        const val MAX_PLAYED = 1000

        val shared by lazy {
            val context = FirebaseApp.getInstance().applicationContext
            val chats = ChatRepository()
            VoicePlayer(
                PhoneVoiceSound(context),
                VoiceFiles.of(context),
                SavedVoiceSettings(context),
                CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
                savePlayed = { message, uid -> chats.markPlayed(message.chatId, message.id, uid) },
            )
        }
    }
}
