package com.ktw.circumvent.data

import android.util.LruCache
import com.ktw.circumvent.util.GifMessage
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import kotlin.math.min
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

/** Downloads GIF files. Kept in memory only: KLIPY doesn't allow stored copies. */
object GifFiles {
    private const val TIMEOUT_MS = 15_000

    /** KLIPY's largest are around 12 MB. */
    private const val MAX_BYTES = 20 * 1024 * 1024

    private val memory = object : LruCache<String, ByteArray>(
        min(40L * 1024 * 1024, Runtime.getRuntime().maxMemory() / 8).toInt(),
    ) {
        override fun sizeOf(key: String, value: ByteArray) = value.size
    }

    fun cached(url: String): ByteArray? = memory.get(url)

    /** Null if it can't be loaded. */
    suspend fun load(url: String): ByteArray? {
        cached(url)?.let { return it }
        if (!GifMessage.isAllowedUrl(url)) return null
        return withContext(Dispatchers.IO) {
            try {
                val connection = URL(url).openConnection() as HttpURLConnection
                // A redirect could lead away from KLIPY.
                connection.instanceFollowRedirects = false
                connection.connectTimeout = TIMEOUT_MS
                connection.readTimeout = TIMEOUT_MS
                try {
                    if (connection.responseCode != 200) return@withContext null
                    val data = ByteArrayOutputStream()
                    connection.inputStream.use { input ->
                        val buffer = ByteArray(32 * 1024)
                        while (true) {
                            // Scrolled away: leave the connection to the GIFs that are on screen.
                            ensureActive()
                            val count = input.read(buffer)
                            if (count < 0) break
                            data.write(buffer, 0, count)
                            if (data.size() > MAX_BYTES) return@withContext null
                        }
                    }
                    data.toByteArray().also { memory.put(url, it) }
                } finally {
                    connection.disconnect()
                }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                null
            }
        }
    }
}
