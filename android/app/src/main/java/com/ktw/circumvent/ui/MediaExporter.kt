package com.ktw.circumvent.ui

import android.widget.Toast
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelProvider.AndroidViewModelFactory.Companion.APPLICATION_KEY
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.ktw.circumvent.data.ExportFiles
import com.ktw.circumvent.data.Gallery
import com.ktw.circumvent.util.ExportedMedia
import com.ktw.circumvent.util.MediaKind
import com.ktw.circumvent.util.MediaViewerTarget
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.io.File

/** Why saving a photo or video didn't work, in words for the user. */
internal object ExportMessages {
    const val NOT_ALLOWED = "To save photos and videos, allow Yak Yak to use storage in your phone's Settings."

    fun downloadFailed(kind: MediaKind) =
        "Couldn't download the ${kind.noun}. Check your connection and try again."

    fun saveFailed(kind: MediaKind) = "Couldn't save the ${kind.noun}. Make sure your phone has free space."
}

/**
 * Saves the photo or video open in the full-screen viewer to the gallery, or gets it ready for the
 * share sheet. Used on the main thread.
 */
class MediaExporter(
    private val target: MediaViewerTarget,
    private val fullSizeFile: suspend (path: String, media: ExportedMedia) -> File,
    private val addToGallery: suspend (File, ExportedMedia) -> Unit,
    /** Shows a short message, also when the viewer is closed by then. */
    private val announce: (String) -> Unit,
    /** Outlives the viewer and the chat, so a tapped Save is not lost. */
    private val scope: CoroutineScope,
) : ViewModel() {
    enum class Activity { SAVING, PREPARING_SHARE }

    val media = ExportedMedia.of(target)

    private val _activity = MutableStateFlow<Activity?>(null)
    val activity: StateFlow<Activity?> = _activity.asStateFlow()

    /** Set when the file is ready; the viewer opens the share sheet for it. */
    private val _fileToShare = MutableStateFlow<File?>(null)
    val fileToShare: StateFlow<File?> = _fileToShare.asStateFlow()

    private var isShareWanted = false

    fun save() = run(Activity.SAVING) {
        val file = download() ?: return@run
        try {
            addToGallery(file, media)
            announce("${media.kind.previewText} saved to your gallery.")
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            announce(ExportMessages.saveFailed(media.kind))
        }
    }

    fun share() {
        if (_activity.value != null) return
        isShareWanted = true
        run(Activity.PREPARING_SHARE) {
            val file = download() ?: return@run
            if (isShareWanted) _fileToShare.value = file
        }
    }

    fun onShareSheetOpened() {
        _fileToShare.value = null
    }

    fun onShareSheetFailed() {
        _fileToShare.value = null
        announce("Couldn't share the ${media.kind.noun}.")
    }

    fun onSavingNotAllowed() = announce(ExportMessages.NOT_ALLOWED)

    /** The viewer went away: don't open a share sheet over whatever came next. */
    fun onViewerClosed() {
        isShareWanted = false
        _fileToShare.value = null
    }

    private fun run(activity: Activity, work: suspend () -> Unit) {
        if (_activity.value != null) return
        _activity.value = activity
        scope.launch {
            try {
                work()
            } finally {
                _activity.value = null
            }
        }
    }

    private suspend fun download(): File? = try {
        fullSizeFile(target.path, media)
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        announce(ExportMessages.downloadFailed(media.kind))
        null
    }

    companion object {
        private val appScope = MainScope()

        fun factory(target: MediaViewerTarget): ViewModelProvider.Factory = viewModelFactory {
            initializer {
                val app = checkNotNull(this[APPLICATION_KEY])
                MediaExporter(
                    target,
                    fullSizeFile = ExportFiles.of(app)::get,
                    addToGallery = Gallery(app)::add,
                    announce = { Toast.makeText(app, it, Toast.LENGTH_LONG).show() },
                    scope = appScope,
                )
            }
        }
    }
}
