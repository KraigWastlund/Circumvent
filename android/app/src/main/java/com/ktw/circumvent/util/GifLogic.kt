package com.ktw.circumvent.util

import com.ktw.circumvent.model.GifAttachment
import org.json.JSONException
import org.json.JSONObject

/**
 * GIF messages in Firestore: a text message that says "GIF" plus a `gif` map, so app versions from
 * before GIFs show the text. Mirrors `isValidGif` in `firebase/firestore.rules`.
 */
object GifMessage {
    const val FALLBACK_TEXT = "GIF"
    const val FIELD = "gif"
    const val MAX_URL_LENGTH = 1000
    const val MAX_TITLE_LENGTH = 200
    const val MAX_DIMENSION = 20_000

    private val allowedUrl = Regex("https://[a-z0-9-]+[.]klipy[.]com/[!-~]+")

    /** Only https files on KLIPY's own hosts, so a message can't make phones load anything else. */
    fun isAllowedUrl(url: String): Boolean = url.length <= MAX_URL_LENGTH && allowedUrl.matches(url)

    /** The `gif` map for the message document. */
    fun fields(gif: GifAttachment): Map<String, Any> = buildMap {
        put("url", gif.url)
        put("width", gif.width)
        put("height", gif.height)
        gif.title?.let { put("title", it) }
    }

    /** Null when there is no GIF or it can't be shown; the message then shows its text. */
    fun decode(value: Any?): GifAttachment? {
        val map = value as? Map<*, *> ?: return null
        return attachment(map["url"], map["width"], map["height"], map["title"] as? String)
    }

    internal fun attachment(url: Any?, width: Any?, height: Any?, title: String?): GifAttachment? {
        if (url !is String || !isAllowedUrl(url)) return null
        return GifAttachment(url, dimension(width) ?: return null, dimension(height) ?: return null, title)
    }

    private fun dimension(value: Any?): Int? = (value as? Number)?.toInt()?.takeIf { it in 1..MAX_DIMENSION }
}

/** One GIF in the picker. */
data class GifResult(
    /** KLIPY's slug. */
    val id: String,
    /** Small file for the picker. */
    val preview: GifAttachment,
    /** Larger file that is sent. */
    val full: GifAttachment,
)

data class GifPage(val results: List<GifResult>, val hasNext: Boolean)

/** KLIPY's trending and search responses. https://docs.klipy.com/gifs-api */
object KlipyResponse {
    /** Entries of a kind this app can't show are skipped. Throws [JSONException] if it isn't a page at all. */
    fun decode(json: String): GifPage {
        val page = JSONObject(json).getJSONObject("data")
        val items = page.getJSONArray("data")
        return GifPage(
            results = (0 until items.length()).mapNotNull { index -> items.optJSONObject(index)?.let(::result) },
            hasNext = page.optBoolean("has_next", false),
        )
    }

    private fun result(item: JSONObject): GifResult? {
        val slug = item.opt("slug") as? String ?: return null
        val files = item.optJSONObject("file") ?: return null
        val title = (item.opt("title") as? String)?.trim()
            ?.take(GifMessage.MAX_TITLE_LENGTH / 2)
            // Not half of an emoji.
            ?.let { if (it.lastOrNull()?.isHighSurrogate() == true) it.dropLast(1) else it }
            ?.ifEmpty { null }

        fun first(vararg sizes: String): GifAttachment? = sizes.firstNotNullOfOrNull { size ->
            files.optJSONObject(size)?.optJSONObject("gif")?.let { file ->
                GifMessage.attachment(file.opt("url"), file.opt("width"), file.opt("height"), title)
            }
        }
        return GifResult(
            id = slug,
            preview = first("sm", "xs", "md", "hd") ?: return null,
            full = first("md", "hd", "sm", "xs") ?: return null,
        )
    }
}
