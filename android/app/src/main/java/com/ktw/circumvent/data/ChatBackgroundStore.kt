package com.ktw.circumvent.data

import androidx.compose.ui.graphics.ImageBitmap
import com.google.firebase.FirebaseApp
import com.ktw.circumvent.util.MediaLimits
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

/**
 * Chat background photos, kept in memory and in the app's cache so a chat opens with its background
 * right away and offline. A path always has the same photo, so nothing here can be out of date.
 *
 * @param Image What [decode] makes: a picture in the app, anything in tests.
 */
class ChatBackgroundStore<Image : Any>(
    private val folder: File,
    private val decode: (ByteArray) -> Image?,
    private val io: CoroutineDispatcher = Dispatchers.IO,
    private val download: suspend (path: String, file: File) -> Unit,
) {
    private val memory = object : LinkedHashMap<String, Image>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Image>) = size > MAX_IN_MEMORY
    }

    fun cached(path: String): Image? = synchronized(memory) { memory[path] }

    /** Null when it isn't on this phone and can't be downloaded right now. */
    suspend fun image(path: String, chatId: String): Image? {
        cached(path)?.let { return it }
        return withContext(io) {
            try {
                val file = file(path, chatId)
                val saved = if (file.exists()) decode(file.readBytes()) else null
                saved?.also { remember(path, it) } ?: run {
                    folder.mkdirs()
                    val partial = File.createTempFile("download", null, folder)
                    try {
                        download(path, partial)
                        // Another photo was chosen meanwhile; don't put this one in its place.
                        ensureActive()
                        save(partial.readBytes(), path, chatId)
                    } finally {
                        partial.delete()
                    }
                }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                null
            }
        }
    }

    /** Keeps a photo that was just uploaded, in place of the chat's earlier one. */
    suspend fun store(jpeg: ByteArray, path: String, chatId: String) {
        withContext(io) { save(jpeg, path, chatId) }
    }

    /** The chat has no background any more. */
    suspend fun remove(chatId: String) {
        withContext(io) { File(folder, chatId).deleteRecursively() }
    }

    private fun save(jpeg: ByteArray, path: String, chatId: String): Image? {
        val image = decode(jpeg) ?: return null
        remember(path, image)
        val file = file(path, chatId)
        // Under another name until complete, so half a photo is never shown.
        val partial = File(file.path + ".partial")
        try {
            file.parentFile?.deleteRecursively()
            file.parentFile?.mkdirs()
            partial.writeBytes(jpeg)
            partial.renameTo(file)
        } catch (_: IOException) {
            // Such as a full phone. It is downloaded again next time.
            partial.delete()
        }
        return image
    }

    private fun remember(path: String, image: Image) {
        synchronized(memory) { memory[path] = image }
    }

    private fun file(path: String, chatId: String) = File(File(folder, chatId), path.substringAfterLast('/'))

    companion object {
        /** They fill the screen, so each takes about as much memory as all photos in a chat. */
        private const val MAX_IN_MEMORY = 3

        fun decodeImage(jpeg: ByteArray): ImageBitmap? = ChatMedia.decode(jpeg, MediaLimits.IMAGE_MAX_PIXELS)

        val shared: ChatBackgroundStore<ImageBitmap> by lazy {
            val context = FirebaseApp.getInstance().applicationContext
            ChatBackgroundStore(
                File(context.cacheDir, "chat-backgrounds"),
                decode = ::decodeImage,
                download = ChatMedia::download,
            )
        }
    }
}
