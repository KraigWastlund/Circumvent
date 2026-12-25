package com.ktw.circumvent.util

import android.annotation.SuppressLint
import androidx.core.util.PatternsCompat

/** A web address, email address or phone number in a message: text from [start] until [end]. */
data class MessageLink(val start: Int, val end: Int, val url: String)

/** Finds what can be tapped in a message. Like MessageLinks.swift on iOS. */
object MessageLinks {
    // Android's regular expressions are not Java's: there \d also matches digits of other scripts,
    // and dashes in brackets are safest escaped.
    private const val HOST = """[\p{L}\p{N}\-]++(?:\.[\p{L}\p{N}\-]++)++"""
    private const val URL_CHARACTER = """[^\s<>"“”]"""

    private val webAddress = Regex("""(?<![\p{L}\p{N}])(https?)(://[\p{L}\p{N}]$URL_CHARACTER*+)""", RegexOption.IGNORE_CASE)
    private val emailAddress = Regex("""(?<![\p{L}\p{N}._%+/\-])[\p{L}\p{N}._%+\-]++@($HOST)""")

    // Not after a slash, which is some other app's scheme or a file path.
    private val bareWebAddress = Regex("""(?<![\p{L}\p{N}@/._\-])($HOST)(?!@)(?::[0-9]{1,5}(?![0-9]))?(?:[/?#]$URL_CHARACTER*+)?""")

    private const val GAP = """(?: ?[\-.\u2010-\u2013] ?|[ \u00A0])?"""
    private const val EXTENSION = """(?: ?,? ?(?:extension|ext\.?|x) ?[0-9]{1,6})?"""
    private val phoneNumber = Regex(
        """(?<![\p{L}\p{N}/@$#_=+.\-])(?:""" +
            // Other countries.
            """\+[2-9](?:[ \u00A0.()\-]{0,3}[0-9]){6,14}""" +
            // 1-800-FLOWERS
            """|(?:\+?1[\-. ])?8[0-9][0-9][\-. ][A-Z]{7}""" +
            // US and Canada, with an area code.
            """|(?:\+?1$GAP)?(?:\([2-9][0-9][0-9]\)$GAP|[2-9][0-9][0-9]$GAP)[2-9][0-9][0-9]$GAP[0-9]{4}$EXTENSION""" +
            // 555-0103
            """|[2-9][0-9][0-9]-[0-9]{4}$EXTENSION""" +
            """)(?![\p{L}\p{N}]|[\-.][0-9])""",
    )
    private val phoneExtension = Regex("""\s*(?:extension|ext\.?|x|#)\s*([0-9]+)\s*$""", RegexOption.IGNORE_CASE)

    /** In the order of the text, never overlapping. */
    fun find(text: String): List<MessageLink> {
        val links = mutableListOf<MessageLink>()
        fun add(start: Int, end: Int, url: String?) {
            if (url != null && links.none { start < it.end && it.start < end }) links += MessageLink(start, end, url)
        }
        webAddress.findAll(text).forEach { match ->
            val shown = trimEnd(match.value)
            val scheme = match.groupValues[1]
            add(match.range.first, match.range.first + shown.length, scheme.lowercase() + shown.drop(scheme.length))
        }
        emailAddress.findAll(text).forEach { match ->
            val url = if (isKnownHost(match.groupValues[1])) "mailto:" + match.value.replace("%", "%25") else null
            add(match.range.first, match.range.last + 1, url)
        }
        bareWebAddress.findAll(text).forEach { match ->
            val shown = trimEnd(match.value)
            val host = match.groupValues[1]
            val url = if (isKnownHost(host) && !isMissingSpace(host)) "http://$shown" else null
            add(match.range.first, match.range.first + shown.length, url)
        }
        phoneNumber.findAll(text).forEach { match ->
            add(match.range.first, match.range.last + 1, phoneUrl(match.value))
        }
        return links.sortedBy { it.start }
    }

    fun phoneUrl(number: String): String? {
        val extension = phoneExtension.find(number)
        val main = if (extension == null) number else number.substring(0, extension.range.first)
        val digits = dialable(main)
        if (digits.isEmpty()) return null
        val plus = if (main.trimStart(' ', '(').startsWith("+")) "+" else ""
        // A comma waits for the call to be answered.
        return "tel:" + plus + digits + (extension?.let { "," + it.groupValues[1] } ?: "")
    }

    /** Only digits; letters as on a phone's keys. */
    private fun dialable(string: String): String = buildString {
        for (character in string.uppercase()) {
            when (character) {
                in '0'..'9' -> append(character)
                in 'A'..'Z' -> append("22233344455566677778889999"[character - 'A'])
            }
        }
    }

    /** Ends in a real top-level domain, so "e.g" or "photo.jpg" are not web addresses. */
    @SuppressLint("RestrictedApi")
    private fun isKnownHost(host: String): Boolean =
        host.length <= 253 &&
            host.substringAfterLast('.').first().isLetter() &&
            PatternsCompat.AUTOLINK_WEB_URL.matcher(host.lowercase()).matches()

    /** "See you at home.My car broke down" */
    private fun isMissingSpace(host: String): Boolean {
        val last = host.substringAfterLast('.')
        return last.first().isUpperCase() && last.drop(1).any { it.isLowerCase() }
    }

    /** Leaves out what belongs to the sentence: a final period, or the bracket around the address. */
    private fun trimEnd(address: String): String {
        val unopened = mapOf(')' to '(', ']' to '[', '}' to '{').mapValuesTo(mutableMapOf()) { (close, open) ->
            address.count { it == close } - address.count { it == open }
        }
        var end = address.length
        while (end > 0) {
            val last = address[end - 1]
            val extra = unopened[last]
            when {
                extra != null && extra > 0 -> unopened[last] = extra - 1
                last !in ".,;:!?'*…’" -> break
            }
            end--
        }
        return address.substring(0, end)
    }
}
