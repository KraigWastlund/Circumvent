package com.ktw.circumvent.data

import android.graphics.BitmapFactory
import android.net.Uri
import android.util.LruCache
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import com.google.firebase.storage.FirebaseStorage
import com.ktw.circumvent.util.ImageSizing
import com.ktw.circumvent.util.MediaLimits
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.tasks.await
import java.io.File

/**
 * Photos and videos sent in chats, by Storage path. A sent file never changes, so a photo here is
 * never out of date. Failures aren't kept: the photo is tried again the next time it's needed.
 */
object ChatMedia {
    enum class Quality(val pixels: Int, memoryBytes: Int) {
        /** In the chat. */
        PREVIEW(720, 48 * 1024 * 1024),

        /** Full screen. Separate, so opening big photos doesn't push out the ones in the chat. */
        FULL(2048, 40 * 1024 * 1024),
        ;

        internal val memory = object : LruCache<String, ImageBitmap>(memoryBytes) {
            override fun sizeOf(key: String, value: ImageBitmap) = value.width * value.height * 4
        }
    }

    // Firebase keeps retrying for 10 minutes by default; say much sooner that something can't load.
    private const val RETRY_MS = 20_000L

    private val storage by lazy {
        FirebaseStorage.getInstance().apply {
            maxDownloadRetryTimeMillis = RETRY_MS
            maxOperationRetryTimeMillis = RETRY_MS
        }
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val loading = mutableMapOf<Pair<String, Quality>, Deferred<ImageBitmap?>>()

    fun cachedPhoto(path: String, quality: Quality): ImageBitmap? = quality.memory.get(path)

    /** Our own picture is already here; no need to download it. */
    fun insertPreview(path: String, image: ImageBitmap) {
        Quality.PREVIEW.memory.put(path, image)
    }

    /** Null if it can't be loaded. Goes on loading when the caller scrolls away. */
    suspend fun photo(path: String, quality: Quality): ImageBitmap? {
        cachedPhoto(path, quality)?.let { return it }
        val key = path to quality
        val download = synchronized(loading) {
            loading.getOrPut(key) {
                scope.async {
                    try {
                        val data = storage.getReference(path).getBytes(MediaLimits.IMAGE_MAX_BYTES).await()
                        decode(data, quality.pixels)?.also { quality.memory.put(path, it) }
                    } catch (_: Exception) {
                        null
                    } finally {
                        synchronized(loading) { loading.remove(key) }
                    }
                }
            }
        }
        return download.await()
    }

    /** Where to stream a video from, or null if it can't be reached. */
    suspend fun videoUri(path: String): Uri? = try {
        storage.getReference(path).downloadUrl.await()
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        null
    }

    /** Puts the full-size photo or video in [file]. Throws when it can't be downloaded. */
    suspend fun download(path: String, file: File) {
        storage.getReference(path).getFile(file).await()
    }

    /** Shrinks pictures much larger than [pixels] on the longest edge. */
    internal fun decode(data: ByteArray, pixels: Int): ImageBitmap? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, options)
        options.inSampleSize = ImageSizing.sampleSize(options.outWidth, options.outHeight, pixels)
        options.inJustDecodeBounds = false
        return BitmapFactory.decodeByteArray(data, 0, data.size, options)?.asImageBitmap()
    }
}
