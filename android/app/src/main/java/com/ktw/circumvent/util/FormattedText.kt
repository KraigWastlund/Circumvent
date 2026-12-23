package com.ktw.circumvent.util

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.util.Locale

/** How a run of characters looks. The default value is plain text. */
data class TextFormat(
    val bold: Boolean = false,
    val italic: Boolean = false,
    val underline: Boolean = false,
    val strikethrough: Boolean = false,
    val highlight: Highlight? = null,
    /** Null is the message's own text color. */
    val color: RgbColor? = null,
    val size: Size = Size.NORMAL,
) {
    enum class Size { SMALL, NORMAL, LARGE }

    /** Light marker colors, the same as on the iPhone. */
    enum class Highlight(val color: RgbColor) {
        YELLOW(RgbColor(255, 235, 89)),
        GREEN(RgbColor(166, 237, 140)),
        BLUE(RgbColor(153, 217, 255)),
        PINK(RgbColor(255, 179, 217)),
        ORANGE(RgbColor(255, 196, 110)),
    }

    companion object {
        val plain = TextFormat()

        /** Values this version doesn't know are skipped. */
        internal fun of(fields: Map<String, Any>) = if (fields.isEmpty()) plain else TextFormat(
            bold = fields["b"] == true,
            italic = fields["i"] == true,
            underline = fields["u"] == true,
            strikethrough = fields["x"] == true,
            highlight = Highlight.entries.find { it.name.lowercase(Locale.ROOT) == fields["h"] },
            color = (fields["c"] as? String)?.let(RgbColor::parse),
            size = when (fields["z"]) {
                "small" -> Size.SMALL
                "large" -> Size.LARGE
                else -> Size.NORMAL
            },
        )
    }
}

/** How a whole line looks. */
data class LineFormat(val list: ListKind = ListKind.NONE, val alignment: Alignment = Alignment.LEFT) {
    enum class ListKind { NONE, BULLET, NUMBER }

    enum class Alignment { LEFT, CENTER, RIGHT }

    companion object {
        val plain = LineFormat()

        internal fun of(fields: Map<String, Any>) = if (fields.isEmpty()) plain else LineFormat(
            list = when (fields["l"]) {
                "bullet" -> ListKind.BULLET
                "number" -> ListKind.NUMBER
                else -> ListKind.NONE
            },
            alignment = when (fields["a"]) {
                "center" -> Alignment.CENTER
                "right" -> Alignment.RIGHT
                else -> Alignment.LEFT
            },
        )
    }
}

/** A stretch of one format, from [start] up to but not including [end]. */
data class FormatRun(val start: Int, val end: Int, val format: TextFormat)

/**
 * One line, without its line break.
 *
 * @property marker The bullet or number drawn in front of it, which is never part of the text.
 */
data class FormattedLine(val start: Int, val end: Int, val format: LineFormat, val marker: String?)

/**
 * A message's words with the formatting they got on an iPhone, to show them and so that editing
 * the words here keeps the formatting on the right ones. Same rules and storage as RichText.swift.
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
    /** All of the text, cut where the format changes. */
    val formatRuns: List<FormatRun> by lazy {
        buildList {
            var start = 0
            while (start < text.length) {
                var end = start + 1
                while (end < text.length && styles[end] == styles[start]) end++
                add(FormatRun(start, end, TextFormat.of(styles[start])))
                start = end
            }
        }
    }

    /** Numbering starts over after any line that isn't numbered. */
    val formattedLines: List<FormattedLine> by lazy {
        var start = 0
        var number = 0
        text.split('\n').mapIndexed { index, line ->
            val format = LineFormat.of(lines[index])
            number = if (format.list == LineFormat.ListKind.NUMBER) number + 1 else 0
            val marker = when (format.list) {
                LineFormat.ListKind.NONE -> null
                LineFormat.ListKind.BULLET -> "•"
                LineFormat.ListKind.NUMBER -> "$number."
            }
            FormattedLine(start, start + line.length, format, marker).also { start = it.end + 1 }
        }
    }

    /** No lists or alignment. */
    val hasPlainLines: Boolean get() = formattedLines.all { it.format == LineFormat.plain }

    val hasBold: Boolean get() = formatRuns.any { it.format.bold }
    val hasLargeText: Boolean get() = formatRuns.any { it.format.size == TextFormat.Size.LARGE }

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
                wire?.takeIf { it.toByteArray().size <= MAX_WIRE_LENGTH }?.let(::JSONObject)
            } catch (_: JSONException) {
                null
            }
            if (json != null && isWellFormed(json) && json.getString("h") == fingerprint(text)) {
                apply(json.optJSONArray("r"), styles)
                apply(json.optJSONArray("p"), lines)
                // Never split a character that takes two units.
                for (index in 1 until text.length) {
                    if (text[index].isLowSurrogate()) styles[index] = styles[index - 1]
                }
            }
            return FormattedText(text, styles, lines)
        }

        private val flags = setOf("b", "i", "u", "x")
        private val names = setOf("h", "c", "z", "l", "a")

        /** With a value of the wrong kind anywhere, the iPhone shows the plain words. */
        private fun isWellFormed(json: JSONObject): Boolean =
            json.opt("v") == 1 && json.opt("h") is String && listOf("r", "p").all { key ->
                val runs = json.optJSONArray(key) ?: return false
                (0 until runs.length()).all { index -> runs.optJSONObject(index)?.let(::isWellFormedRun) == true }
            }

        private fun isWellFormedRun(run: JSONObject): Boolean =
            run.opt("s") is Int && run.opt("n") is Int &&
                flags.all { run.isNull(it) || run.get(it) is Boolean } &&
                names.all { run.isNull(it) || run.get(it) is String }

        /** Runs that don't fit the text are skipped, as on the iPhone. */
        private fun apply(runs: JSONArray?, to: MutableList<Map<String, Any>>) {
            for (index in 0 until (runs?.length() ?: 0)) {
                val run = runs?.optJSONObject(index) ?: continue
                val start = run.optInt("s", -1)
                val count = run.optInt("n", -1)
                if (start < 0 || count <= 0 || start > to.size || count > to.size - start) continue
                val fields = run.keys().asSequence().filter { it != "s" && it != "n" && !run.isNull(it) }
                    .associateWith { run.get(it) }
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
