package com.ktw.circumvent.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.MediaStore
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.FileProvider
import com.ktw.circumvent.data.CameraFiles
import com.ktw.circumvent.util.MediaKind
import com.ktw.circumvent.util.MediaLimits
import java.io.File
import java.io.IOException

class ChatCamera(val takePhoto: () -> Unit, val takeVideo: () -> Unit)

/**
 * Takes photos and videos with the phone's own camera app. It needs camera access too; see [rememberCameraAccess].
 * [onTaken] gets a source for `MediaOutbox.send`. Null on a device without a camera.
 */
@Composable
fun rememberChatCamera(onTaken: (String) -> Unit, onError: (String) -> Unit): ChatCamera? {
    val context = LocalContext.current
    val files = remember { CameraFiles.shared(context) }
    // Saved: Android may close the app while the camera is open.
    var waitingPath by rememberSaveable { mutableStateOf<String?>(null) }

    fun finish(isTaken: Boolean) {
        val file = File(waitingPath ?: return)
        waitingPath = null
        if (isTaken) {
            val source = shareableUri(context, file).toString()
            files.keepForSending(source, file)
            onTaken(source)
        } else {
            file.delete()
        }
    }

    val photo = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture(), ::finish)
    val video = rememberLauncherForActivityResult(CaptureShortVideo(), ::finish)

    LaunchedEffect(files) { files.deleteLeftovers(waiting = waitingPath?.let(::File)) }

    fun open(kind: MediaKind) {
        val problem = try {
            val file = files.create(kind)
            waitingPath = file.path
            (if (kind == MediaKind.IMAGE) photo else video).launch(shareableUri(context, file))
            return
        } catch (_: ActivityNotFoundException) {
            "Yak Yak can't find a camera app. If yours is turned off, turn it on in your phone's Settings, under Apps."
        } catch (_: SecurityException) {
            "Couldn't open the camera."
        } catch (_: IOException) {
            "Couldn't open the camera. Your phone may be out of space."
        }
        finish(isTaken = false)
        onError(problem)
    }

    val access = rememberCameraAccess { open(MediaKind.valueOf(it)) }

    if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) return null
    return ChatCamera(takePhoto = { access(MediaKind.IMAGE.name) }, takeVideo = { access(MediaKind.VIDEO.name) })
}

/** An address that another app can be given access to. */
fun shareableUri(context: Context, file: File): Uri =
    FileProvider.getUriForFile(context, "${context.packageName}.files", file)

/** Asks the camera app to stop by itself, so a recording can't turn out to be too large to send. */
private class CaptureShortVideo : ActivityResultContracts.CaptureVideo() {
    override fun createIntent(context: Context, input: Uri): Intent = super.createIntent(context, input)
        .putExtra(MediaStore.EXTRA_DURATION_LIMIT, MediaLimits.MAX_RECORDING_SECONDS)
        .putExtra(MediaStore.EXTRA_VIDEO_QUALITY, 1)
}
