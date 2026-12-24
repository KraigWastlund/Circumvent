package com.ktw.circumvent.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import com.ktw.circumvent.util.MessageCipher
import java.io.File
import java.security.KeyStore
import java.util.Base64
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec
import org.json.JSONObject

/** The keys of one user's chats, as the server last gave them. */
data class ChatKeyring(
    val uid: String,
    /** Chat ID to key. */
    val keys: Map<String, SecretKeySpec>,
    /** Whether to encrypt new messages. Off until everyone's app can read them. */
    val encrypts: Boolean,
    val fetchedAtMs: Long,
) {
    /** Never the keys, wherever this may end up being printed. */
    override fun toString(): String = "ChatKeyring(${keys.size} keys)"

    fun toJson(): String = JSONObject()
        .put("uid", uid)
        .put("keys", JSONObject(keys.mapValues { Base64.getEncoder().encodeToString(it.value.encoded) }))
        .put("encrypts", encrypts)
        .put("fetchedAt", fetchedAtMs)
        .toString()

    companion object {
        fun fromJson(json: String): ChatKeyring {
            val data = JSONObject(json)
            val keys = data.getJSONObject("keys")
            return ChatKeyring(
                uid = data.getString("uid"),
                keys = keys.keys().asSequence().mapNotNull { id ->
                    MessageCipher.key(keys.getString(id))?.let { id to it }
                }.toMap(),
                encrypts = data.getBoolean("encrypts"),
                fetchedAtMs = data.getLong("fetchedAt"),
            )
        }
    }
}

/** Keeps the keyring on this phone, so messages can be read offline. */
interface ChatKeyStore {
    fun load(): ChatKeyring?

    /** Null erases it. */
    fun save(keyring: ChatKeyring?)
}

/**
 * A file encrypted with a key that never leaves the Android Keystore. It isn't backed up: another
 * phone couldn't read it. If it can't be read or written, the keys are asked for again.
 */
class KeystoreChatKeyStore(private val context: () -> Context) : ChatKeyStore {
    private val file by lazy { AtomicFile(File(context().noBackupFilesDir, "chat-keys")) }

    override fun load(): ChatKeyring? = runCatching {
        if (!file.baseFile.exists()) return null
        val key = existingKey() ?: return null
        MessageCipher.open(String(file.readFully()), key)?.let(ChatKeyring::fromJson)
    }.getOrNull()

    override fun save(keyring: ChatKeyring?) {
        if (keyring == null) {
            erase()
            return
        }
        // A Keystore key can stop working, such as after a system update. A new one is as good.
        runCatching { write(keyring) }.recoverCatching {
            erase()
            write(keyring)
        }.onFailure { erase() }
    }

    private fun write(keyring: ChatKeyring) {
        val sealed = MessageCipher.seal(keyring.toJson(), existingKey() ?: newKey())
        val stream = file.startWrite()
        try {
            stream.write(sealed.toByteArray())
            file.finishWrite(stream)
        } catch (error: Exception) {
            file.failWrite(stream)
            throw error
        }
    }

    private fun erase() {
        runCatching { file.delete() }
        runCatching { keystore().deleteEntry(ALIAS) }
    }

    private fun keystore(): KeyStore = KeyStore.getInstance(PROVIDER).apply { load(null) }

    private fun existingKey(): SecretKey? = keystore().getKey(ALIAS, null) as? SecretKey

    private fun newKey(): SecretKey {
        val purposes = KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        val spec = KeyGenParameterSpec.Builder(ALIAS, purposes)
            .setKeySize(MessageCipher.KEY_BYTES * 8)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).apply { init(spec) }.generateKey()
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val ALIAS = "chatKeys"
    }
}
