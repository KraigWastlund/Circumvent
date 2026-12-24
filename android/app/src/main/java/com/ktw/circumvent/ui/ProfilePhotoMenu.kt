package com.ktw.circumvent.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.FileProvider
import com.ktw.circumvent.data.ProfilePhotoProcessor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

/**
 * Choose, take or remove a profile photo, for profile setup and Settings. A new photo is first
 * positioned on the crop screen; [onPicked] gets the finished JPEG. Cancelling does nothing.
 */
@Composable
fun ProfilePhotoMenu(
    hasPhoto: Boolean,
    isBusy: Boolean,
    onPicked: (ByteArray) -> Unit,
    onRemove: () -> Unit,
    onError: (String) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var menuOpen by remember { mutableStateOf(false) }
    var isPreparing by remember { mutableStateOf(false) }
    // Paths, and saved: Android may close the app while the camera is open.
    var cameraPath by rememberSaveable { mutableStateOf<String?>(null) }
    var cropPath by rememberSaveable { mutableStateOf<String?>(null) }
    var cropPhoto by remember { mutableStateOf<Bitmap?>(null) }

    val library = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            isPreparing = true
            try {
                cropPath = withContext(Dispatchers.IO) { ProfilePhotoFiles.copy(context, uri) }.path
            } catch (_: IOException) {
                onError("Couldn't read that photo.")
            } catch (_: SecurityException) {
                onError("Couldn't read that photo.")
            } finally {
                isPreparing = false
            }
        }
    }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { saved ->
        val path = cameraPath
        cameraPath = null
        if (path != null) {
            if (saved) cropPath = path else File(path).delete()
        }
    }

    fun openLibrary() {
        try {
            library.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
        } catch (_: ActivityNotFoundException) {
            onError("There's no app on this phone to choose a photo with.")
        }
    }

    fun openCamera() {
        try {
            val file = ProfilePhotoFiles.create(context)
            cameraPath = file.path
            camera.launch(ProfilePhotoFiles.shareableUri(context, file))
        } catch (_: ActivityNotFoundException) {
            cameraPath = null
            onError("There's no camera app on this phone.")
        } catch (_: IOException) {
            cameraPath = null
            onError("Couldn't open the camera.")
        } catch (_: SecurityException) {
            cameraPath = null
            onError("Couldn't open the camera.")
        }
    }
    val cameraAccess = rememberCameraAccess { openCamera() }

    fun closeCrop() {
        cropPath?.let { File(it).delete() }
        cropPath = null
        cropPhoto = null
    }

    LaunchedEffect(cropPath) {
        val path = cropPath ?: return@LaunchedEffect
        try {
            cropPhoto = withContext(Dispatchers.IO) { ProfilePhotoProcessor.decodeForCropping(File(path)) }
        } catch (error: IOException) {
            closeCrop()
            onError(error.message.orEmpty())
        }
    }

    val busy = isBusy || isPreparing || cropPath != null
    Box {
        TextButton(onClick = { menuOpen = true }, enabled = !busy) {
            Text(if (busy) "Updating photo…" else if (hasPhoto) "Change photo" else "Add photo")
        }
        DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
            DropdownMenuItem(
                text = { Text("Choose Photo") },
                leadingIcon = { Icon(Icons.Filled.PhotoLibrary, contentDescription = null) },
                onClick = { menuOpen = false; openLibrary() },
            )
            if (context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
                DropdownMenuItem(
                    text = { Text("Take Photo") },
                    leadingIcon = { Icon(Icons.Filled.PhotoCamera, contentDescription = null) },
                    onClick = { menuOpen = false; cameraAccess("photo") },
                )
            }
            if (hasPhoto) {
                val red = MaterialTheme.colorScheme.error
                DropdownMenuItem(
                    text = { Text("Remove Photo", color = red) },
                    leadingIcon = { Icon(Icons.Filled.Delete, contentDescription = null, tint = red) },
                    onClick = { menuOpen = false; onRemove() },
                )
            }
        }
    }

    cropPhoto?.let { photo ->
        ProfilePhotoCropDialog(
            photo = photo,
            onCancel = ::closeCrop,
            onConfirm = { square ->
                closeCrop()
                scope.launch {
                    isPreparing = true
                    try {
                        onPicked(withContext(Dispatchers.Default) { ProfilePhotoProcessor.squareJpeg(photo, square) })
                    } catch (error: IOException) {
                        onError(error.message.orEmpty())
                    } finally {
                        isPreparing = false
                    }
                }
            },
        )
    }
}

/** The original photo, kept in the app's cache only until it is cropped. */
private object ProfilePhotoFiles {
    fun create(context: Context): File {
        val folder = File(context.cacheDir, "profile-photos")
        folder.mkdirs()
        // Left over if the app was closed halfway.
        folder.listFiles()?.forEach { it.delete() }
        return File.createTempFile("photo", ".jpg", folder)
    }

    fun copy(context: Context, uri: Uri): File {
        val file = create(context)
        val input = context.contentResolver.openInputStream(uri) ?: throw IOException("No photo")
        input.use { source -> file.outputStream().use { source.copyTo(it) } }
        return file
    }

    /** An address the camera app may write to. */
    fun shareableUri(context: Context, file: File): Uri =
        FileProvider.getUriForFile(context, "${context.packageName}.files", file)
}
