package com.ktw.circumvent.data

import com.google.firebase.functions.FirebaseFunctionsException

/** What to show when a call to one of the app's server functions fails. */
object ServerErrors {
    const val UNREACHABLE = "Couldn't reach Yak Yak. Check your connection and try again."

    /** For these the server's message is written for people, such as "This group is full (16 members).". */
    private val explained = setOf(
        "INVALID_ARGUMENT",
        "FAILED_PRECONDITION",
        "PERMISSION_DENIED",
        "NOT_FOUND",
        "ALREADY_EXISTS",
        "RESOURCE_EXHAUSTED",
    )

    /** [fallback] is for errors that only say something like "INTERNAL". [code] is the error code's name. */
    fun text(code: String, message: String?, fallback: String): String = when (code) {
        "UNAVAILABLE", "DEADLINE_EXCEEDED" -> UNREACHABLE
        "UNAUTHENTICATED" -> "Sign in again to continue."
        in explained -> message?.takeIf(String::isNotBlank) ?: fallback
        else -> fallback
    }

    fun text(error: Throwable, fallback: String): String =
        if (error is FirebaseFunctionsException) text(error.code.name, error.message, fallback) else fallback
}
