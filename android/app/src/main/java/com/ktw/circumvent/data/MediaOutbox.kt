package com.ktw.circumvent.data

import androidx.compose.ui.graphics.ImageBitmap
import com.google.firebase.FirebaseApp
import com.ktw.circumvent.util.MediaException
import com.ktw.circumvent.util.MediaKind
import com.ktw.circumvent.util.MediaLimits
import com.ktw.circumvent.util.MediaMessageDraft
import com.ktw.circumvent.util.PendingMedia
import com.ktw.circumvent.util.UploadProgress
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.File

/** A photo, video or voice message ready to upload. */
class PreparedMedia(
    val content: Content,
    val sizeBytes: Long,
    val width: Int?,
    val height: Int?,
    val durationSeconds: Double? = null,
    /** JPEG; null for a voice message, and for a video that no picture could be taken from. */
    val thumbnail: ByteArray?,
    val preview: ImageBitmap?,
    val waveform: String? = null,
) {
    sealed interface Content {
        class Bytes(val data: ByteArray) : Content

        /** A temporary file, deleted once it is sent or discarded. */
        class TempFile(val file: File) : Content
    }
}

/** The work of sending, apart from [MediaOutbox] so that can be tested. */
interface MediaSendSteps {
    fun newMessageId(chatId: String): String

    /** Keeps [source], a content URI, readable until [close]. */
    fun open(source: String): MediaKind
    suspend fun prepare(source: String, kind: MediaKind): PreparedMedia

    /** A video from the composer's video button, just as it was recorded. Null when it must be converted. */
    suspend fun recordedClip(source: String): PreparedMedia?

    /** Converts such a video. */
    suspend fun convertClip(source: String): PreparedMedia

    /** [onProgress] gets how much of the thumbnail and of the photo or video is uploaded, each 0 to 1. */
    suspend fun upload(media: PreparedMedia, draft: MediaMessageDraft, onProgress: (Double, Double) -> Unit)
    suspend fun send(draft: MediaMessageDraft)
    fun close(source: String, prepared: PreparedMedia?)
}

/**
 * Sends photos, videos and voice messages: prepare, upload, then write the message. It belongs to the app rather
 * than to a screen, so leaving the chat doesn't stop a send. It is in memory only: what isn't sent
 * when the app is closed is gone. Used on the main thread.
 */
class MediaOutbox(private val steps: MediaSendSteps, private val scope: CoroutineScope) {
    private class Send(val source: String, val isClip: Boolean = false) {
        var prepared: PreparedMedia? = null
        var work: Job? = null
    }

    private val _items = MutableStateFlow<List<PendingMedia>>(emptyList())
    /** In the order they were picked. */
    val items: StateFlow<List<PendingMedia>> = _items.asStateFlow()

    private val sends = mutableMapOf<String, Send>()

    /** One at a time: phones can convert few videos at once, and big photos take much memory. */
    private val preparing = Mutex()

    fun send(source: String, chatId: String, senderId: String) = send(Send(source), chatId, senderId)

    /** A video from the composer's video button. It is recorded small, so it usually goes out unchanged. */
    fun sendClip(source: String, chatId: String, senderId: String) =
        send(Send(source, isClip = true), chatId, senderId)

    private fun send(send: Send, chatId: String, senderId: String) {
        val item = PendingMedia(steps.newMessageId(chatId), chatId, senderId, steps.open(send.source))
        sends[item.id] = send
        _items.update { it + item }
        start(item.id)
    }

    /** The recording's file is deleted once it is sent or discarded. */
    fun sendVoice(recording: VoiceRecording, chatId: String, senderId: String) {
        val item = PendingMedia(
            steps.newMessageId(chatId),
            chatId,
            senderId,
            MediaKind.AUDIO,
            durationSeconds = recording.durationSeconds,
            waveform = recording.waveform,
        )
        sends[item.id] = Send(recording.file.path).apply {
            prepared = PreparedMedia(
                PreparedMedia.Content.TempFile(recording.file),
                recording.sizeBytes,
                width = null,
                height = null,
                durationSeconds = recording.durationSeconds,
                thumbnail = null,
                preview = null,
                waveform = recording.waveform,
            )
        }
        _items.update { it + item }
        start(item.id)
    }

    fun retry(id: String) {
        val phase = item(id)?.phase as? PendingMedia.Phase.Failed ?: return
        if (phase.canRetry) start(id)
    }

    fun discard(id: String) {
        sends[id]?.work?.cancel()
        remove(id)
    }

    /** Drops what someone else was sending: they signed out. */
    fun keepOnly(uid: String?) {
        _items.value.filter { it.senderId != uid }.forEach { discard(it.id) }
    }

    private fun start(id: String) {
        val send = sends[id] ?: return
        setPhase(id, if (send.prepared == null) PendingMedia.Phase.Preparing else PendingMedia.Phase.Uploading(0.0))
        send.work = scope.launch {
            val item = item(id) ?: return@launch
            try {
                process(item, send)
                remove(id)
            } catch (error: CancellationException) {
                throw error
            } catch (error: MediaException) {
                setPhase(id, PendingMedia.Phase.Failed(error.message.orEmpty(), error.canRetry))
            } catch (error: Exception) {
                val message = ChatAccess.errorText("send that ${item.kind.noun}", error)
                setPhase(id, PendingMedia.Phase.Failed(message, canRetry = true))
            }
        }
    }

    private suspend fun process(item: PendingMedia, send: Send) {
        val media = send.prepared ?: prepare(item, send).also { send.prepared = it }
        MediaLimits.validate(media.sizeBytes, item.kind)
        change(item.id) {
            it.copy(
                preview = media.preview,
                width = media.width,
                height = media.height,
                durationSeconds = media.durationSeconds,
                phase = PendingMedia.Phase.Uploading(0.0),
            )
        }
        val draft = MediaMessageDraft(
            chatId = item.chatId,
            senderId = item.senderId,
            objectId = item.id,
            kind = item.kind,
            width = media.width,
            height = media.height,
            durationSeconds = media.durationSeconds,
            sizeBytes = media.sizeBytes,
            hasThumbnail = media.thumbnail != null,
            waveform = media.waveform,
        )
        steps.upload(media, draft) { thumbnail, main ->
            change(item.id) {
                // A late report must not undo what came after the upload.
                if (it.phase !is PendingMedia.Phase.Uploading) return@change it
                it.copy(phase = PendingMedia.Phase.Uploading(UploadProgress.combined(thumbnail, main)))
            }
        }
        setPhase(item.id, PendingMedia.Phase.Sending)
        steps.send(draft)
    }

    private suspend fun prepare(item: PendingMedia, send: Send): PreparedMedia {
        if (!send.isClip) return preparing.withLock { steps.prepare(send.source, item.kind) }
        // Not behind a long video that is being converted.
        return steps.recordedClip(send.source) ?: preparing.withLock { steps.convertClip(send.source) }
    }

    private fun item(id: String): PendingMedia? = _items.value.firstOrNull { it.id == id }

    private fun setPhase(id: String, phase: PendingMedia.Phase) = change(id) { it.copy(phase = phase) }

    private fun change(id: String, change: (PendingMedia) -> PendingMedia) {
        _items.update { items -> items.map { if (it.id == id) change(it) else it } }
    }

    private fun remove(id: String) {
        sends.remove(id)?.let { steps.close(it.source, it.prepared) }
        _items.update { items -> items.filterNot { it.id == id } }
    }

    companion object {
        val shared by lazy {
            MediaOutbox(
                AppMediaSendSteps(FirebaseApp.getInstance().applicationContext),
                CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
            )
        }
    }
}
