package com.ktw.circumvent.auth

import android.app.Activity
import com.google.firebase.FirebaseException
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.PhoneAuthCredential
import com.google.firebase.auth.PhoneAuthOptions
import com.google.firebase.auth.PhoneAuthProvider
import com.ktw.circumvent.util.PhoneNumberNormalizer
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.tasks.await
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

data class CodeSent(
    val e164: String,
    val verificationId: String,
    val resendToken: PhoneAuthProvider.ForceResendingToken?,
)

class PhoneAuthClient(
    private val auth: FirebaseAuth = FirebaseAuth.getInstance(),
) {
    suspend fun sendCode(
        activity: Activity,
        rawPhone: String,
        resendToken: PhoneAuthProvider.ForceResendingToken? = null,
    ): CodeSent {
        val e164 = PhoneNumberNormalizer.normalize(rawPhone)
            ?: throw PhoneAuthInputException.invalidPhone()

        return suspendCancellableCoroutine { continuation ->
            val callbacks = object : PhoneAuthProvider.OnVerificationStateChangedCallbacks() {
                override fun onVerificationCompleted(credential: PhoneAuthCredential) {
                    if (!continuation.isActive) return
                    auth.signInWithCredential(credential)
                        .addOnSuccessListener {
                            if (continuation.isActive) {
                                continuation.resume(CodeSent(e164, verificationId = "", resendToken = null))
                            }
                        }
                        .addOnFailureListener { error ->
                            if (continuation.isActive) continuation.resumeWithException(error)
                        }
                }

                override fun onVerificationFailed(exception: FirebaseException) {
                    if (continuation.isActive) continuation.resumeWithException(exception)
                }

                override fun onCodeSent(
                    verificationId: String,
                    token: PhoneAuthProvider.ForceResendingToken,
                ) {
                    if (continuation.isActive) {
                        continuation.resume(CodeSent(e164, verificationId, token))
                    }
                }
            }

            val builder = PhoneAuthOptions.newBuilder(auth)
                .setPhoneNumber(e164)
                .setTimeout(60L, TimeUnit.SECONDS)
                .setActivity(activity)
                .setCallbacks(callbacks)
            if (resendToken != null) {
                builder.setForceResendingToken(resendToken)
            }
            PhoneAuthProvider.verifyPhoneNumber(builder.build())
        }
    }

    suspend fun verify(verificationId: String, code: String) {
        if (verificationId.isBlank()) throw PhoneAuthInputException.missingVerification()
        val trimmed = code.trim()
        if (trimmed.length != 6 || !trimmed.all { it.isDigit() }) throw PhoneAuthInputException.invalidCode()
        val credential = PhoneAuthProvider.getCredential(verificationId, trimmed)
        auth.signInWithCredential(credential).await()
    }
}
