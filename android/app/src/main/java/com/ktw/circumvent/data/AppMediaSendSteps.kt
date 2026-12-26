package com.ktw.circumvent.data

import android.content.Context
import android.content.Intent
import android.net.Uri
import com.google.firebase.storage.FirebaseStorage
import com.google.firebase.storage.StorageException
import com.google.firebase.storage.StorageMetadata
import com.google.firebase.storage.StorageReference
import com.google.firebase.storage.UploadTask
import com.ktw.circumvent.util.MediaException
import com.ktw.circumvent.util.MediaKind
import com.ktw.circumvent.util.MediaMessageDraft
import com.ktw.circumvent.util.PendingMedia
import com.ktw.circumvent.util.PendingText
import com.ktw.circumvent.util.VideoQuality
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

class AppMediaSendSteps(
    private val context: Context,
    private val chats: ChatRepository = ChatRepository(),
    private val storage: FirebaseStorage = FirebaseStorage.getInstance(),
) : MediaSendSteps {
    private val processor = MediaProcessor(context)
    private val voiceFiles = VoiceFiles.of(context)

    init {
        // Left by sends that were going on when the app was closed.
        processor.deleteTemporaryFiles()
        VoiceRecorder.deleteLeftovers(context)
        context.contentResolver.persistedUriPermissions.forEach { release(it.uri) }
    }

    override fun newMessageId(chatId: String): String = chats.newMessageId(chatId)

    override fun open(source: String): MediaKind {
        val uri = Uri.parse(source)
        // Without this, access can end with the screen that picked it. Not every source offers it.
        runCatching { context.contentResolver.takePersistableUriPermission(uri, READ) }
        val type = runCatching { context.contentResolver.getType(uri) }.getOrNull()
        return if (type?.startsWith("video/") == true) MediaKind.VIDEO else MediaKind.IMAGE
    }

    override suspend fun prepare(source: String, kind: MediaKind): PreparedMedia = when (kind) {
        MediaKind.IMAGE -> processor.photo(Uri.parse(source))
        MediaKind.VIDEO -> processor.video(Uri.parse(source))
        // Comes prepared; see `MediaOutbox.sendVoice`.
        MediaKind.AUDIO -> throw MediaException.unreadable()
    }

    override suspend fun recordedClip(source: String): PreparedMedia? =
        CameraFiles.shared(context).file(source)?.let { processor.recordedClip(it) }

    override suspend fun convertClip(source: String): PreparedMedia =
        processor.video(Uri.parse(source), listOf(VideoQuality.CLIP))

    override suspend fun upload(media: PreparedMedia, draft: MediaMessageDraft, onProgress: (Double, Double) -> Unit) {
        val thumbnailPath = draft.thumbnailPath
        if (thumbnailPath != null && media.thumbnail != null) {
            // Before the message appears, so it doesn't start out empty.
            media.preview?.let { ChatMedia.insertPreview(thumbnailPath, it) }
            put(PreparedMedia.Content.Bytes(media.thumbnail), thumbnailPath, "image/jpeg") { onProgress(it, 0.0) }
        }
        put(media.content, draft.mediaPath, draft.kind.contentType) { onProgress(1.0, it) }
        if (draft.kind == MediaKind.AUDIO && media.content is PreparedMedia.Content.TempFile) {
            // Our own recording is already here; no need to download it to play it.
            voiceFiles.add(draft.chatId, draft.objectId, media.content.file)
        }
    }

    override suspend fun send(draft: MediaMessageDraft) = chats.sendMedia(draft)

    override suspend fun sendText(item: PendingMedia, text: PendingText) =
        chats.sendText(item.chatId, item.senderId, text.text, text.effect, text.mentions, id = item.id)

    override fun close(source: String, prepared: PreparedMedia?) {
        (prepared?.content as? PreparedMedia.Content.TempFile)?.file?.delete()
        release(Uri.parse(source))
        CameraFiles.shared(context).release(source)
    }

    private fun release(uri: Uri) {
        runCatching { context.contentResolver.releasePersistableUriPermission(uri, READ) }
    }

    private suspend fun put(
        content: PreparedMedia.Content,
        path: String,
        contentType: String,
        onProgress: (Double) -> Unit,
    ) {
        val metadata = StorageMetadata.Builder().setContentType(contentType).build()
        val ref = storage.getReference(path)
        try {
            startUpload(ref, content, metadata).awaitWithProgress(onProgress)
        } catch (error: StorageException) {
            throw MediaException(uploadMessage(error), cause = error)
        }
    }

    private fun startUpload(ref: StorageReference, content: PreparedMedia.Content, metadata: StorageMetadata) =
        when (content) {
            is PreparedMedia.Content.Bytes -> ref.putBytes(content.data, metadata)
            is PreparedMedia.Content.TempFile -> ref.putFile(Uri.fromFile(content.file), metadata)
        }

    /** Unlike `await`, cancelling also stops the upload. */
    private suspend fun UploadTask.awaitWithProgress(onProgress: (Double) -> Unit) =
        suspendCancellableCoroutine { continuation ->
            addOnProgressListener {
                if (it.totalByteCount > 0) onProgress(it.bytesTransferred.toDouble() / it.totalByteCount)
            }
            addOnSuccessListener { if (continuation.isActive) continuation.resume(Unit) }
            addOnFailureListener { if (continuation.isActive) continuation.resumeWithException(it) }
            continuation.invokeOnCancellation { cancel() }
        }

    private fun uploadMessage(error: StorageException): String = when (error.errorCode) {
        StorageException.ERROR_NOT_AUTHENTICATED, StorageException.ERROR_NOT_AUTHORIZED ->
            "You don't have permission to send media in this chat."
        StorageException.ERROR_QUOTA_EXCEEDED -> "Storage is full right now. Try again later."
        StorageException.ERROR_RETRY_LIMIT_EXCEEDED -> "Upload timed out. Check your connection and try again."
        else -> "Upload failed. Check your connection and try again."
    }

    private companion object {
        const val READ = Intent.FLAG_GRANT_READ_URI_PERMISSION
    }
}
