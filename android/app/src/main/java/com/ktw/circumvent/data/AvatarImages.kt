package com.ktw.circumvent.data

import android.content.Context
import android.graphics.BitmapFactory
import android.net.http.HttpResponseCache
import android.util.LruCache
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import kotlin.math.min

/**
 * Downloaded profile photos by URL. Every new photo gets a new URL, so a photo here is never out
 * of date. Failures aren't kept: the photo is tried again the next time it comes on screen.
 */
object AvatarImages {
    private const val MEMORY_BYTES = 24 * 1024 * 1024
    private const val DISK_BYTES = 20L * 1024 * 1024
    private const val MAX_DOWNLOAD_BYTES = 4 * 1024 * 1024
    private const val TIMEOUT_MS = 15_000

    private val memory = object : LruCache<String, ImageBitmap>(MEMORY_BYTES) {
        override fun sizeOf(key: String, value: ImageBitmap) = value.width * value.height * 4
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val loading = mutableMapOf<String, Deferred<ImageBitmap?>>()

    /** Keeps downloads on the phone, so photos also show after a restart without a connection. */
    fun keepOnDisk(context: Context) {
        if (HttpResponseCache.getInstalled() != null) return
        try {
            HttpResponseCache.install(File(context.cacheDir, "http"), DISK_BYTES)
        } catch (_: IOException) {
            // Photos are downloaded again after a restart.
        }
    }

    fun cached(url: String): ImageBitmap? = memory.get(url)

    /** Our own new photo is already here; no need to download it. */
    fun insert(url: String, jpeg: ByteArray) {
        decode(jpeg)?.let { memory.put(url, it) }
    }

    suspend fun load(url: String): ImageBitmap? {
        cached(url)?.let { return it }
        val download = synchronized(loading) {
            loading.getOrPut(url) {
                scope.async {
                    try {
                        download(url)?.let(::decode)?.also { memory.put(url, it) }
                    } finally {
                        synchronized(loading) { loading.remove(url) }
                    }
                }
            }
        }
        return download.await()
    }

    private fun download(url: String): ByteArray? {
        if (!url.startsWith("https://")) return null
        return try {
            val connection = URL(url).openConnection() as HttpURLConnection
            try {
                connection.connectTimeout = TIMEOUT_MS
                connection.readTimeout = TIMEOUT_MS
                if (connection.responseCode in 200..299) connection.inputStream.use(::readLimited) else null
            } finally {
                connection.disconnect()
            }
        } catch (_: IOException) {
            null
        }
    }

    private fun readLimited(input: InputStream): ByteArray? {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) return output.toByteArray()
            output.write(buffer, 0, count)
            if (output.size() > MAX_DOWNLOAD_BYTES) return null
        }
    }

    fun decode(data: ByteArray): ImageBitmap? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, options)
        var sample = 1
        while (min(options.outWidth, options.outHeight) / (sample * 2) >= ProfilePhotoProcessor.MAX_PIXELS) sample *= 2
        options.inJustDecodeBounds = false
        options.inSampleSize = sample
        return BitmapFactory.decodeByteArray(data, 0, data.size, options)?.asImageBitmap()
    }
}
