package com.ktw.circumvent.data

import com.google.firebase.FirebaseNetworkException
import com.google.firebase.functions.FirebaseFunctionsException
import java.io.IOException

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

    fun text(error: Throwable, fallback: String): String = when {
        isConnectionProblem(error) -> UNREACHABLE
        error is FirebaseFunctionsException -> text(error.code.name, error.message, fallback)
        else -> fallback
    }

    /** For the name search, where some codes mean something else than the server's message says. */
    fun searchText(code: String, message: String?): String = when (code) {
        "RESOURCE_EXHAUSTED" -> "Too many searches. Wait a minute and try again."
        // The function itself is missing: finding nobody is not an error.
        "NOT_FOUND" -> "Name search isn't available yet."
        else -> text(code, message, SEARCH_FAILED)
    }

    fun searchText(error: Throwable): String = when {
        isConnectionProblem(error) -> UNREACHABLE
        error is FirebaseFunctionsException -> searchText(error.code.name, error.message)
        else -> SEARCH_FAILED
    }

    fun isAlreadyMember(error: Throwable): Boolean =
        error is FirebaseFunctionsException && error.code == FirebaseFunctionsException.Code.ALREADY_EXISTS

    /** With no connection, the Functions library reports "INTERNAL" and keeps the reason as the cause. */
    fun isConnectionProblem(error: Throwable): Boolean =
        generateSequence(error) { it.cause }.take(MAX_CAUSES)
            .any { it is IOException || it is FirebaseNetworkException }

    private const val SEARCH_FAILED = "Search failed. Try again."
    private const val MAX_CAUSES = 10
}
