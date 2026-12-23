package com.ktw.circumvent.util

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * A message's words with the formatting they got on an iPhone, so that editing the words here
 * keeps the formatting on the right ones. Same rules and storage as RichText.swift.
 *
 * Stored in the message's `formatting` field as JSON:
 * `{"v":1,"h":"…","r":[{"s":0,"n":5,"b":true}],"p":[{"s":0,"n":2,"l":"bullet"}]}`.
 * `r` are runs of characters (UTF-16 start and length), `p` runs of lines (first line, count),
 * and `h` is a fingerprint of the text the formatting belongs to.
 *
 * @property styles One per character: the run's fields other than `s` and `n`; empty is plain.
 * @property lines The same for each line. There is always at least one line.
 */
class FormattedText private constructor(
    val text: String,
    private val styles: List<Map<String, Any>>,
    private val lines: List<Map<String, Any>>,
) {
    /**
     * The text after a change by typing, pasting or autocorrect. Only the part that really
     * differs gets a new style; everything around it keeps its own.
     */
    fun withText(newText: String): FormattedText {
        if (newText == text) return this
        val start = text.commonPrefixWith(newText).length
        val shared = text.substring(start).commonSuffixWith(newText.substring(start)).length
        val oldEnd = text.length - shared
        val added = newText.substring(start, newText.length - shared)
        val line = text.take(start).count { it == '\n' }
        val removedLines = text.substring(start, oldEnd).count { it == '\n' }
        return FormattedText(
            newText,
            styles.take(start) + List(added.length) { styleForNewText(start, oldEnd) } + styles.drop(oldEnd),
            // New lines continue the line they were split from.
            lines.take(line + 1) + List(added.count { it == '\n' }) { lines[line] } +
                lines.drop(line + 1 + removedLines),
        )
    }

    /** Without blank space and lines around the text, as messages are sent. */
    fun trimmed(): FormattedText {
        val content = text.trim()
        if (content == text) return this
        val start = text.length - text.trimStart().length
        val firstLine = text.take(start).count { it == '\n' }
        return FormattedText(
            content,
            styles.subList(start, start + content.length),
            lines.subList(firstLine, firstLine + content.count { it == '\n' } + 1),
        )
    }

    /** What to save in `formatting`; null when nothing is formatted. */
    fun toWire(): String? {
        val runs = runs(styles)
        val paragraphs = runs(lines)
        if (runs.length() == 0 && paragraphs.length() == 0) return null
        return JSONObject()
            .put("v", 1)
            .put("h", fingerprint(text))
            .put("r", runs)
            .put("p", paragraphs)
            .toString()
            // The rules refuse more. The words matter most.
            .takeIf { it.toByteArray().size <= MAX_WIRE_LENGTH }
    }

    /**
     * That of the text it replaces, or plain if that had several styles: there is no telling
     * which words those were for. Typing in between continues the style before it on the same
     * line, else the one after it.
     */
    private fun styleForNewText(start: Int, oldEnd: Int): Map<String, Any> = when {
        start < oldEnd -> styles.subList(start, oldEnd).distinct().singleOrNull() ?: emptyMap()
        start > 0 && text[start - 1] != '\n' -> styles[start - 1]
        start < text.length && text[start] != '\n' -> styles[start]
        else -> emptyMap()
    }

    companion object {
        /** Same limit as `isValidFormatting` in the rules. */
        private const val MAX_WIRE_LENGTH = 20_000

        /** Plain when [wire] is missing, not understood, or belongs to another text. */
        fun of(text: String, wire: String?): FormattedText {
            val styles = MutableList(text.length) { emptyMap<String, Any>() }
            val lines = MutableList(text.count { it == '\n' } + 1) { emptyMap<String, Any>() }
            val json = try {
                wire?.let(::JSONObject)
            } catch (_: JSONException) {
                null
            }
            if (json != null && json.optInt("v") == 1 && json.optString("h") == fingerprint(text)) {
                apply(json.optJSONArray("r"), styles)
                apply(json.optJSONArray("p"), lines)
            }
            return FormattedText(text, styles, lines)
        }

        /** Runs that don't fit the text are skipped, as on the iPhone. */
        private fun apply(runs: JSONArray?, to: MutableList<Map<String, Any>>) {
            for (index in 0 until (runs?.length() ?: 0)) {
                val run = runs?.optJSONObject(index) ?: continue
                val start = run.optInt("s", -1)
                val count = run.optInt("n", -1)
                if (start < 0 || count <= 0 || start > to.size || count > to.size - start) continue
                val fields = run.keys().asSequence().filter { it != "s" && it != "n" }.associateWith { run.get(it) }
                for (position in start until start + count) to[position] = fields
            }
        }

        private fun runs(items: List<Map<String, Any>>): JSONArray {
            val result = JSONArray()
            var start = 0
            while (start < items.size) {
                var end = start + 1
                while (end < items.size && items[end] == items[start]) end++
                if (items[start].isNotEmpty()) {
                    val run = JSONObject().put("s", start).put("n", end - start)
                    items[start].forEach { (key, value) -> run.put(key, value) }
                    result.put(run)
                }
                start = end
            }
            return result
        }

        /** Must give the same as `StickyNote.stableHash` in the iPhone app, in hexadecimal. */
        internal fun fingerprint(text: String): String {
            var hash = 0xcbf29ce484222325uL
            for (byte in text.toByteArray()) hash = (hash xor byte.toUByte().toULong()) * 0x100000001b3uL
            hash = (hash xor (hash shr 30)) * 0xbf58476d1ce4e5b9uL
            hash = (hash xor (hash shr 27)) * 0x94d049bb133111ebuL
            return (hash xor (hash shr 31)).toString(16)
        }
    }
}
