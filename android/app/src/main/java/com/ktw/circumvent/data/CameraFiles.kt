package com.ktw.circumvent.data

import android.content.Context
import com.ktw.circumvent.util.MediaKind
import java.io.File
import java.io.IOException

/**
 * Photos and videos just taken for a chat. The camera app writes them to the app's cache, where
 * they stay until they are sent or discarded. Used on the main thread.
 */
class CameraFiles(private val folder: File) {
    /** By the source that [MediaOutbox] knows them by. */
    private val sending = mutableMapOf<String, File>()

    /** An empty file for the camera app to write to. */
    @Throws(IOException::class)
    fun create(kind: MediaKind): File {
        folder.mkdirs()
        return File.createTempFile("camera", ".${kind.fileExtension}", folder)
    }

    /** Keeps [file] until [release] is called with the same [source]. */
    fun keepForSending(source: String, file: File) {
        sending[source] = file
    }

    /** Deletes the file of [source]. Does nothing for one that wasn't taken with the camera. */
    fun release(source: String) {
        sending.remove(source)?.delete()
    }

    /** Deletes what was left when the app was closed, but not [waiting], which the camera may still be writing. */
    fun deleteLeftovers(waiting: File?) {
        folder.listFiles()?.forEach { if (it != waiting && it !in sending.values) it.delete() }
    }

    companion object {
        private var instance: CameraFiles? = null

        /** The folder is also in `res/xml/file_paths.xml`. */
        fun shared(context: Context): CameraFiles =
            instance ?: CameraFiles(File(context.cacheDir, "chat-camera")).also { instance = it }
    }
}
