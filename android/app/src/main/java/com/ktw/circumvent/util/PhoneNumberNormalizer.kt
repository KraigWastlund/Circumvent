package com.ktw.circumvent.util

object PhoneNumberNormalizer {
    const val DEFAULT_COUNTRY_CODE = "1"
    private val e164Regex = Regex("^\\+[1-9][0-9]{6,14}$")

    fun normalize(raw: String, defaultCountryCode: String = DEFAULT_COUNTRY_CODE): String? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        val hasPlus = trimmed.startsWith("+")
        val digits = trimmed.filter { it.isDigit() }
        if (digits.isEmpty()) return null

        val e164Digits = when {
            hasPlus -> digits
            digits.length == 10 -> defaultCountryCode + digits
            digits.length == 11 && digits.startsWith(defaultCountryCode) -> digits
            digits.startsWith(defaultCountryCode) && digits.length > 11 -> digits
            else -> return null
        }
        val candidate = "+$e164Digits"
        return candidate.takeIf { isValidE164(it) }
    }

    fun isValidE164(value: String): Boolean = e164Regex.matches(value)

    fun formatForDisplay(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.startsWith("+") && !trimmed.startsWith("+1")) {
            return "+" + trimmed.drop(1).filter { it.isDigit() || it == ' ' }
        }
        val digits = raw.filter { it.isDigit() }
        val national = if (digits.startsWith("1") && digits.length > 10) digits.drop(1) else digits
        val limited = national.take(10)
        return when (limited.length) {
            0 -> if (raw.startsWith("+")) "+1 " else ""
            in 1..3 -> limited
            in 4..6 -> "(${limited.take(3)}) ${limited.drop(3)}"
            else -> "(${limited.take(3)}) ${limited.drop(3).take(3)}-${limited.drop(6)}"
        }
    }

    fun prettyE164(e164: String): String {
        if (!e164.startsWith("+1") || e164.length != 12) return e164
        return formatForDisplay(e164.drop(2))
    }
}
