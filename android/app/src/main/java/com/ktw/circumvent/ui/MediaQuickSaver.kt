package com.ktw.circumvent.ui

import android.content.Context
import android.widget.Toast
import com.ktw.circumvent.data.ExportFiles
import com.ktw.circumvent.data.Gallery
import com.ktw.circumvent.util.ExportedMedia
import com.ktw.circumvent.util.MediaViewerTarget
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.io.File

/**
 * Saves photos and videos to the gallery from the button beside them in a chat. One for the whole
 * app, so a tapped save goes on, and still shows, after scrolling or leaving the chat. Used on the
 * main thread.
 */
class MediaQuickSaver(
    private val fullSizeFile: suspend (path: String, media: ExportedMedia) -> File,
    private val addToGallery: suspend (File, ExportedMedia) -> Unit,
    /** Shows a short message. Only for failures: the button itself shows a checkmark. */
    private val announce: (String) -> Unit,
    private val scope: CoroutineScope,
) {
    enum class Phase { SAVING, SAVED }

    private val _phases = MutableStateFlow<Map<String, Phase>>(emptyMap())

    /** By path in Storage. Nothing for what can be saved now. */
    val phases: StateFlow<Map<String, Phase>> = _phases.asStateFlow()

    /** Does nothing while the same file is being saved, or was a moment ago. */
    fun save(target: MediaViewerTarget) {
        val path = target.path
        if (path in _phases.value) return
        _phases.update { it + (path to Phase.SAVING) }
        scope.launch {
            try {
                if (saveNow(path, ExportedMedia.of(target))) {
                    _phases.update { it + (path to Phase.SAVED) }
                    delay(SAVED_MS)
                }
            } finally {
                _phases.update { it - path }
            }
        }
    }

    fun onSavingNotAllowed() = announce(ExportMessages.NOT_ALLOWED)

    private suspend fun saveNow(path: String, media: ExportedMedia): Boolean {
        val file = orAnnounce(ExportMessages.downloadFailed(media.kind)) { fullSizeFile(path, media) } ?: return false
        return orAnnounce(ExportMessages.saveFailed(media.kind)) { addToGallery(file, media) } != null
    }

    private suspend fun <T : Any> orAnnounce(failure: String, work: suspend () -> T): T? = try {
        work()
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        announce(failure)
        null
    }

    companion object {
        /** How long the checkmark shows. */
        const val SAVED_MS = 1_800L

        private var shared: MediaQuickSaver? = null

        fun shared(context: Context): MediaQuickSaver = shared ?: run {
            val app = context.applicationContext
            MediaQuickSaver(
                fullSizeFile = ExportFiles.of(app)::get,
                addToGallery = Gallery(app)::add,
                announce = { Toast.makeText(app, it, Toast.LENGTH_LONG).show() },
                scope = MainScope(),
            ).also { shared = it }
        }
    }
}
