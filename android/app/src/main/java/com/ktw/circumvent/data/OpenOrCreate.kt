package com.ktw.circumvent.data

import com.google.firebase.firestore.FirebaseFirestoreException
import kotlinx.coroutines.CancellationException

/** The server won't let this 1:1 chat start. Doesn't say why, so nobody is told they were blocked. */
class CannotStartChatException(cause: Throwable) : Exception("You can't start this chat right now.", cause)

internal val Throwable.isFirestorePermissionDenied: Boolean
    get() = this is FirebaseFirestoreException && code == FirebaseFirestoreException.Code.PERMISSION_DENIED

/**
 * Returns what [read] finds, or runs [create] and reads again. Null means it was created but
 * couldn't be read back.
 *
 * The rules refuse reading a chat that doesn't exist yet, so a refused first read means "create it".
 */
internal suspend fun <T : Any> openOrCreate(
    isRefused: (Throwable) -> Boolean = { it.isFirestorePermissionDenied },
    read: suspend () -> T?,
    create: suspend () -> Unit,
): T? {
    try {
        read()?.let { return it }
    } catch (error: Exception) {
        if (!isRefused(error)) throw error
    }
    try {
        create()
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        // The other person may have started the same chat a moment ago.
        readOrNull(read)?.let { return it }
        throw if (isRefused(error)) CannotStartChatException(error) else error
    }
    return readOrNull(read)
}

private suspend fun <T : Any> readOrNull(read: suspend () -> T?): T? = try {
    read()
} catch (error: CancellationException) {
    throw error
} catch (_: Exception) {
    null
}
