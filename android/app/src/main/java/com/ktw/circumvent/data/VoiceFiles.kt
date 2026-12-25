package com.ktw.circumvent.data

import android.content.Context
import com.ktw.circumvent.model.Message
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

/** Downloaded voice messages, kept in the app's cache so they play again without a connection. */
class VoiceFiles(
    private val folder: File,
    private val io: CoroutineDispatcher = Dispatchers.IO,
    private val download: suspend (path: String, file: File) -> Unit,
) {
    /** Throws when it isn't here yet and can't be downloaded. */
    suspend fun get(message: Message): File = withContext(io) {
        val file = file(message.chatId, message.id)
        if (file.exists()) return@withContext file
        val path = message.mediaPath ?: throw IOException("No recording")
        file.parentFile?.mkdirs()
        // Under another name until complete, so half a file is never played.
        val partial = File.createTempFile("download", null, file.parentFile)
        try {
            download(path, partial)
            if (partial.length() == 0L || !partial.renameTo(file)) throw IOException("Nothing downloaded")
        } finally {
            partial.delete()
        }
        file
    }

    /** Keeps a copy of [recording], which was just sent. If that fails, it's downloaded when played. */
    suspend fun add(chatId: String, messageId: String, recording: File) = withContext(io) {
        val file = file(chatId, messageId)
        // Under another name until complete, as in `get`.
        val partial = File(file.path + ".partial")
        try {
            recording.copyTo(partial, overwrite = true)
            partial.renameTo(file)
        } catch (_: IOException) {
            partial.delete()
        }
    }

    suspend fun remove(chatId: String, messageId: String) {
        withContext(io) { file(chatId, messageId).delete() }
    }

    /** Removes the recordings of messages that were deleted for everyone. */
    suspend fun removeDeleted(chatId: String, messages: List<Message>) = withContext(io) {
        val kept = File(folder, chatId).list().orEmpty().toSet()
        if (kept.isEmpty()) return@withContext
        messages.forEach { if (!it.isVoice && fileName(it.id) in kept) file(chatId, it.id).delete() }
    }

    private fun file(chatId: String, messageId: String) = File(File(folder, chatId), fileName(messageId))

    private fun fileName(messageId: String) = "$messageId.m4a"

    companion object {
        fun of(context: Context) =
            VoiceFiles(File(context.cacheDir, "voice-messages"), download = ChatMedia::download)
    }
}
