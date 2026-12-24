package com.ktw.circumvent.data

import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.annotation.RequiresApi
import com.ktw.circumvent.util.ExportedMedia
import com.ktw.circumvent.util.MediaKind
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.util.UUID

/**
 * Full-size photos and videos downloaded to save or share. The app they are shared with may read
 * them after the viewer is closed, so they stay in the app's cache for a while.
 */
class ExportFiles(
    private val folder: File,
    private val now: () -> Long = System::currentTimeMillis,
    private val download: suspend (path: String, file: File) -> Unit,
) {
    /** The file at [path] in Storage, under a readable name. Throws when it can't be downloaded. */
    suspend fun get(path: String, media: ExportedMedia): File = withContext(Dispatchers.IO) {
        deleteOld()
        // Its own folder, because the files' names are all the same.
        val file = File(File(folder, UUID.nameUUIDFromBytes(path.toByteArray()).toString()), media.shareName)
        if (file.exists()) {
            file.parentFile?.setLastModified(now())
            return@withContext file
        }
        file.parentFile?.mkdirs()
        // Under another name until complete, so half a file is never saved or shared.
        val partial = File.createTempFile("download", null, file.parentFile)
        try {
            download(path, partial)
            if (partial.length() == 0L || !partial.renameTo(file)) throw IOException("Nothing downloaded")
        } finally {
            partial.delete()
        }
        file
    }

    private fun deleteOld() {
        folder.listFiles()?.forEach { if (now() - it.lastModified() > KEEP_MS) it.deleteRecursively() }
    }

    companion object {
        const val KEEP_MS = 60L * 60 * 1000

        /** The folder is also in `res/xml/file_paths.xml`. */
        fun of(context: Context) =
            ExportFiles(File(context.cacheDir, "chat-export"), download = ChatMedia::download)
    }
}

/** Adds photos and videos to the phone's gallery, in an album named after the app. */
class Gallery(private val context: Context) {
    /** Throws when it can't be saved, for example because the phone is full. */
    suspend fun add(file: File, media: ExportedMedia) = withContext(Dispatchers.IO) {
        val name = media.galleryName(System.currentTimeMillis())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) insert(file, media, name) else copy(file, media, name)
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun insert(file: File, media: ExportedMedia, name: String) {
        val resolver = context.contentResolver
        val collection = when (media.kind) {
            MediaKind.IMAGE -> MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            MediaKind.VIDEO -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            MediaKind.AUDIO -> throw IOException("Voice messages aren't saved to the gallery")
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, media.contentType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "${directory(media.kind)}/$ALBUM")
            // Other apps don't see it until it is complete.
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values) ?: throw IOException("Gallery refused the file")
        try {
            val output = resolver.openOutputStream(uri) ?: throw IOException("Gallery file can't be written")
            output.use { to -> file.inputStream().use { it.copyTo(to) } }
            val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            if (resolver.update(uri, done, null, null) == 0) throw IOException("Gallery file is gone")
        } catch (error: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw error
        }
    }

    /** Android 9 and older. Needs [android.Manifest.permission.WRITE_EXTERNAL_STORAGE]. */
    @Suppress("DEPRECATION")
    private fun copy(file: File, media: ExportedMedia, name: String) {
        val album = File(Environment.getExternalStoragePublicDirectory(directory(media.kind)), ALBUM)
        album.mkdirs()
        val saved = File(album, name)
        // Never overwrites; the time in the name, to the millisecond, keeps names apart.
        try {
            file.copyTo(saved)
        } catch (error: Exception) {
            if (error !is FileAlreadyExistsException) saved.delete()
            throw error
        }
        MediaScannerConnection.scanFile(context, arrayOf(saved.path), arrayOf(media.contentType), null)
    }

    private fun directory(kind: MediaKind) =
        if (kind == MediaKind.IMAGE) Environment.DIRECTORY_PICTURES else Environment.DIRECTORY_MOVIES

    private companion object {
        const val ALBUM = "Yak Yak"
    }
}
