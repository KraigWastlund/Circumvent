package com.ktw.circumvent.util

import java.security.GeneralSecurityException
import java.text.BreakIterator
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Encrypts the text of messages before it is stored, so the database holds no readable text.
 *
 * Stored form: "yy1:" + base64(12-byte nonce + AES-256-GCM ciphertext + 16-byte tag). Text
 * without that form is from before encryption and is shown as it is. Every chat has its own key,
 * which the server gives to its members; see ChatKeys.
 * Keep the same as MessageCipher.swift and `functions/src/messageCrypto.ts`.
 */
object MessageCipher {
    const val KEY_BYTES = 32
    const val MAX_PREVIEW_LENGTH = 280
    private const val PREFIX = "yy1:"
    private const val NONCE_BYTES = 12
    private const val TAG_BYTES = 16

    /** Null when it isn't a key. */
    fun key(base64: String): SecretKeySpec? = decode(base64)?.takeIf { it.size == KEY_BYTES }?.let { SecretKeySpec(it, "AES") }

    fun isSealed(text: String): Boolean = sealedBytes(text) != null

    fun seal(text: String, key: SecretKey): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        // Makes a new random nonce.
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val sealed = cipher.doFinal(text.toByteArray())
        return PREFIX + Base64.getEncoder().encodeToString(cipher.iv + sealed)
    }

    /** Null when it isn't encrypted text, or not with this key. */
    fun open(text: String, key: SecretKey): String? {
        val bytes = sealedBytes(text) ?: return null
        return try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BYTES * 8, bytes, 0, NONCE_BYTES))
            String(cipher.doFinal(bytes, NONCE_BYTES, bytes.size - NONCE_BYTES))
        } catch (_: GeneralSecurityException) {
            null
        }
    }

    /**
     * The start of a message for the chat list. The server counts Unicode code points, and an
     * emoji can be several; one that doesn't fit is left out whole.
     */
    fun preview(text: String): String {
        if (text.codePointCount(0, text.length) <= MAX_PREVIEW_LENGTH) return text
        val end = text.offsetByCodePoints(0, MAX_PREVIEW_LENGTH)
        val characters = BreakIterator.getCharacterInstance().apply { setText(text) }
        val whole = if (characters.isBoundary(end)) end else characters.preceding(end)
        return text.take(if (whole > 0) whole else end)
    }

    private fun sealedBytes(text: String): ByteArray? =
        if (!text.startsWith(PREFIX)) null
        else decode(text.substring(PREFIX.length))?.takeIf { it.size >= NONCE_BYTES + TAG_BYTES }

    /** Like the server, only accepts base64 exactly as it would be written. */
    private fun decode(base64: String): ByteArray? = try {
        Base64.getDecoder().decode(base64).takeIf { Base64.getEncoder().encodeToString(it) == base64 }
    } catch (_: IllegalArgumentException) {
        null
    }
}
