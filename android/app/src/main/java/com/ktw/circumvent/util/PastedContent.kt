package com.ktw.circumvent.util

/** What a paste, or something inserted from the keyboard, holds. */
class PastedContent(private val items: List<Item>, private val clipTypes: List<String>) {
    /** [type] is what the app that owns [uri] says it is; null when it doesn't say. */
    class Item(val text: CharSequence? = null, val uri: String? = null, val type: String? = null)

    val hasText: Boolean get() = items.any { it.text != null }

    /**
     * Addresses of the pictures to send. None when there is text to paste instead: copying from a
     * document can add a picture of the text.
     */
    val pictures: List<String>
        get() = if (items.any { !it.text.isNullOrBlank() }) {
            emptyList()
        } else {
            items.filter(::isPicture).mapNotNull { it.uri }.take(MediaLimits.MAX_PICKED)
        }

    private fun isPicture(item: Item): Boolean = when (item.type) {
        // Some keyboards say it only for the paste as a whole.
        null, "application/octet-stream" -> clipTypes.any(::isPictureType)
        else -> isPictureType(item.type)
    }

    private fun isPictureType(type: String) = type.startsWith("image/", ignoreCase = true)
}
