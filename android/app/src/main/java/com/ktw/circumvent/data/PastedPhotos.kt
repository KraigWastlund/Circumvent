package com.ktw.circumvent.data

import android.content.Context
import android.net.Uri
import com.ktw.circumvent.util.MediaKind
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.InputStream

/**
 * Copies pasted photos into the app's cache. Access to the original ends when something else is
 * copied or the keyboard is done with it, which can be before the photo is sent or retried.
 */
class PastedPhotos(
    private val files: CameraFiles,
    private val sourceOf: (File) -> String,
    private val open: (String) -> InputStream?,
) {
    /** A source for [MediaOutbox.send], or null when the photo can't be read. Call on the main thread. */
    suspend fun copy(address: String): String? {
        var source: String? = null
        return try {
            val file = files.create(MediaKind.IMAGE)
            // Before copying, so it isn't taken for a leftover.
            source = sourceOf(file).also { files.keepForSending(it, file) }
            val size = withContext(Dispatchers.IO) {
                open(address)?.use { from -> file.outputStream().use { from.copyTo(it) } } ?: 0
            }
            if (size > 0) source else null.also { files.release(source) }
        } catch (error: Exception) {
            source?.let(files::release)
            if (error is CancellationException) throw error
            // The app it was copied from can fail in any way.
            null
        }
    }

    companion object {
        fun from(context: Context) = PastedPhotos(
            files = CameraFiles.shared(context),
            sourceOf = { Uri.fromFile(it).toString() },
            open = { context.contentResolver.openInputStream(Uri.parse(it)) },
        )
    }
}
