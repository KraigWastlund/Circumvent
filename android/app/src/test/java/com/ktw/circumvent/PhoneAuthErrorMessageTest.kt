package com.ktw.circumvent

import com.google.firebase.FirebaseException
import com.google.firebase.FirebaseNetworkException
import com.google.firebase.FirebaseTooManyRequestsException
import com.google.firebase.auth.FirebaseAuthException
import com.google.firebase.auth.FirebaseAuthInvalidCredentialsException
import com.ktw.circumvent.auth.PhoneAuthErrorMessage
import com.ktw.circumvent.auth.PhoneAuthInputException
import org.junit.Assert.assertEquals
import org.junit.Test
import java.net.UnknownHostException

class PhoneAuthErrorMessageTest {
    private val raw = "Raw Firebase text"

    private fun assertBoth(expected: String, error: Throwable) {
        assertEquals(expected, PhoneAuthErrorMessage.forSendingCode(error))
        assertEquals(expected, PhoneAuthErrorMessage.forVerifyingCode(error))
    }

    @Test
    fun knownErrorsShowTheSameSentencesAsTheIPhone() {
        val wrongCode = "That code isn't right. Check the text message and try again."
        val expired = "That code has expired. Tap Resend code to get a new one."
        val badNumber = "That phone number isn't right. Check it and try again."
        val tooMany = "Too many tries. Wait a while, then try again."
        mapOf(
            "ERROR_INVALID_VERIFICATION_CODE" to wrongCode,
            "ERROR_MISSING_VERIFICATION_CODE" to wrongCode,
            "ERROR_SESSION_EXPIRED" to expired,
            "ERROR_INVALID_VERIFICATION_ID" to expired,
            "ERROR_MISSING_VERIFICATION_ID" to expired,
            "ERROR_INVALID_PHONE_NUMBER" to badNumber,
            "ERROR_MISSING_PHONE_NUMBER" to badNumber,
            "ERROR_QUOTA_EXCEEDED" to tooMany,
            "ERROR_WEB_CONTEXT_CANCELED" to "Sign-in was cancelled. Try again.",
            "ERROR_USER_DISABLED" to "This account has been turned off.",
        ).forEach { (code, message) ->
            assertBoth(message, FirebaseAuthInvalidCredentialsException(code, raw))
        }
        assertBoth(tooMany, FirebaseTooManyRequestsException(raw))
    }

    @Test
    fun noConnectionIsFoundEvenWhenWrapped() {
        val message = "Can't connect. Check your internet connection and try again."
        assertBoth(message, FirebaseNetworkException(raw))
        assertBoth(message, UnknownHostException(raw))
        assertBoth(message, FirebaseException(raw, UnknownHostException(raw)))
    }

    @Test
    fun unknownErrorsNeverShowRawText() {
        listOf(
            FirebaseException(raw),
            FirebaseAuthException("ERROR_APP_NOT_AUTHORIZED", raw),
            IllegalStateException(raw),
        ).forEach { error ->
            assertEquals(
                "We couldn't send a code. Try again in a few minutes.",
                PhoneAuthErrorMessage.forSendingCode(error),
            )
            assertEquals(
                "We couldn't sign you in. Try again in a few minutes.",
                PhoneAuthErrorMessage.forVerifyingCode(error),
            )
        }
    }

    @Test
    fun inputProblemsKeepTheirOwnMessage() {
        assertBoth(
            "Enter a valid phone number, including country code if it is outside the US.",
            PhoneAuthInputException.invalidPhone(),
        )
        assertBoth("Request a new verification code and try again.", PhoneAuthInputException.missingVerification())
        assertBoth("Enter the 6-digit code from the text message.", PhoneAuthInputException.invalidCode())
    }
}
