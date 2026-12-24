package com.ktw.circumvent.auth

import com.google.firebase.FirebaseNetworkException
import com.google.firebase.FirebaseTooManyRequestsException
import com.google.firebase.auth.FirebaseAuthException
import java.io.IOException

/** A sign-in problem found before asking Firebase. Its message is written for the user. */
class PhoneAuthInputException(val userMessage: String) : Exception(userMessage) {
    companion object {
        fun invalidPhone() = PhoneAuthInputException(
            "Enter a valid phone number, including country code if it is outside the US.",
        )

        fun missingVerification() = PhoneAuthInputException("Request a new verification code and try again.")

        fun invalidCode() = PhoneAuthInputException("Enter the 6-digit code from the text message.")
    }
}

/**
 * Turns sign-in errors into short, plain messages. Firebase's own text is written for developers.
 * Keep the wording the same as `PhoneAuthErrorMessage` in the iPhone app.
 */
object PhoneAuthErrorMessage {
    const val WRONG_CODE = "That code isn't right. Check the text message and try again."
    const val EXPIRED_CODE = "That code has expired. Tap Resend code to get a new one."
    const val TOO_MANY_TRIES = "Too many tries. Wait a while, then try again."
    const val NO_CONNECTION = "Can't connect. Check your internet connection and try again."
    const val BAD_PHONE_NUMBER = "That phone number isn't right. Check it and try again."
    const val CANCELLED = "Sign-in was cancelled. Try again."
    const val ACCOUNT_DISABLED = "This account has been turned off."
    const val SEND_FAILED = "We couldn't send a code. Try again in a few minutes."
    const val VERIFY_FAILED = "We couldn't sign you in. Try again in a few minutes."

    fun forSendingCode(error: Throwable): String = messageFor(error) ?: SEND_FAILED

    fun forVerifyingCode(error: Throwable): String = messageFor(error) ?: VERIFY_FAILED

    // Firebase can wrap the real cause, such as a lost connection, in a general error.
    private fun messageFor(error: Throwable): String? =
        generateSequence(error) { it.cause }.take(MAX_CAUSES).firstNotNullOfOrNull(::ownMessageFor)

    private fun ownMessageFor(error: Throwable): String? = when (error) {
        is PhoneAuthInputException -> error.userMessage
        is FirebaseNetworkException, is IOException -> NO_CONNECTION
        is FirebaseTooManyRequestsException -> TOO_MANY_TRIES
        is FirebaseAuthException -> messageForCode(error.errorCode)
        else -> null
    }

    private fun messageForCode(code: String): String? = when (code) {
        "ERROR_INVALID_VERIFICATION_CODE", "ERROR_MISSING_VERIFICATION_CODE" -> WRONG_CODE
        "ERROR_SESSION_EXPIRED", "ERROR_INVALID_VERIFICATION_ID", "ERROR_MISSING_VERIFICATION_ID" -> EXPIRED_CODE
        "ERROR_QUOTA_EXCEEDED" -> TOO_MANY_TRIES
        "ERROR_INVALID_PHONE_NUMBER", "ERROR_MISSING_PHONE_NUMBER" -> BAD_PHONE_NUMBER
        "ERROR_WEB_CONTEXT_CANCELED" -> CANCELLED
        "ERROR_USER_DISABLED" -> ACCOUNT_DISABLED
        else -> null
    }

    private const val MAX_CAUSES = 10
}
