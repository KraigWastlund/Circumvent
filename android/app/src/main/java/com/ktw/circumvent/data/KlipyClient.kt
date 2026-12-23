package com.ktw.circumvent.data

import com.ktw.circumvent.BuildConfig
import com.ktw.circumvent.util.GifPage
import com.ktw.circumvent.util.KlipyResponse
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** Its message is shown to the user. */
class GifSearchException private constructor(message: String) : Exception(message) {
    companion object {
        fun rateLimited() = GifSearchException("Too many GIF searches right now. Try again in a little while.")
        fun unavailable() = GifSearchException("Couldn't load GIFs. Check your connection and try again.")
    }
}

/** Where the GIF picker gets its GIFs. */
interface GifSource {
    /** Trending when [query] is blank, else a search. [page] starts at 1. Throws [GifSearchException]. */
    suspend fun page(query: String, page: Int): GifPage

    /** Says which GIF was sent. Best effort. */
    suspend fun reportShare(slug: String, query: String)
}

/**
 * KLIPY's GIF API. KLIPY requires requests to come straight from the app, results to be shown in
 * the order returned, and GIFs to be loaded from the addresses it returns.
 * No user id is sent: KLIPY's `customer_id` is optional.
 */
class KlipyClient(private val apiKey: String) : GifSource {
    override suspend fun page(query: String, page: Int): GifPage = withContext(Dispatchers.IO) {
        try {
            val connection = open(pageUrl(apiKey, query, page))
            try {
                when (connection.responseCode) {
                    200 -> KlipyResponse.decode(connection.inputStream.use { it.readBytes() }.decodeToString())
                    429 -> throw GifSearchException.rateLimited()
                    else -> throw GifSearchException.unavailable()
                }
            } finally {
                connection.disconnect()
            }
        } catch (error: CancellationException) {
            throw error
        } catch (error: GifSearchException) {
            throw error
        } catch (_: Exception) {
            throw GifSearchException.unavailable()
        }
    }

    override suspend fun reportShare(slug: String, query: String) = withContext(Dispatchers.IO) {
        try {
            val connection = open(shareUrl(apiKey, slug))
            try {
                connection.requestMethod = "POST"
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.outputStream.use { it.write(JSONObject().put("q", query).toString().toByteArray()) }
                connection.responseCode
            } finally {
                connection.disconnect()
            }
        } catch (_: IOException) {
        }
        Unit
    }

    private fun open(url: String) = (URL(url).openConnection() as HttpURLConnection).apply {
        connectTimeout = TIMEOUT_MS
        readTimeout = TIMEOUT_MS
    }

    companion object {
        private const val TIMEOUT_MS = 15_000
        private const val PER_PAGE = 24

        /** Null while the app has no key; there is no GIF in the + menu then. */
        val shared: KlipyClient? = BuildConfig.KLIPY_API_KEY.trim().ifEmpty { null }?.let(::KlipyClient)

        internal fun pageUrl(apiKey: String, query: String, page: Int): String {
            val trimmed = query.trim()
            val path = if (trimmed.isEmpty()) "trending" else "search"
            // Family app: KLIPY's strictest filter.
            val url = "${base(apiKey)}/$path?page=$page&per_page=$PER_PAGE&content_filter=high&format_filter=gif"
            return if (trimmed.isEmpty()) url else "$url&q=${encode(trimmed)}"
        }

        internal fun shareUrl(apiKey: String, slug: String): String = "${base(apiKey)}/share/${encode(slug)}"

        private fun base(apiKey: String) = "https://api.klipy.com/api/v1/${encode(apiKey)}/gifs"

        private fun encode(value: String) = URLEncoder.encode(value, "UTF-8").replace("+", "%20")
    }
}
