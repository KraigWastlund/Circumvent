package com.ktw.circumvent.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat

internal fun Context.isAllowed(permission: String): Boolean =
    ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

/**
 * For opening the phone's camera app: because the manifest has the CAMERA permission, Android only
 * lets us do that once it is granted. Call the result with what to do; [onGranted] gets it back,
 * after asking if needed. It is a name rather than a function so it outlasts the question.
 */
@Composable
fun rememberCameraAccess(onGranted: (String) -> Unit): (String) -> Unit {
    val context = LocalContext.current
    var waiting by rememberSaveable { mutableStateOf<String?>(null) }
    var isDenied by rememberSaveable { mutableStateOf(false) }
    val question = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { isGranted ->
        val action = waiting
        waiting = null
        if (!isGranted) isDenied = true else if (action != null) onGranted(action)
    }
    if (isDenied) CameraAccessDialog(onClose = { isDenied = false })
    return { action ->
        if (context.isAllowed(Manifest.permission.CAMERA)) {
            onGranted(action)
        } else {
            waiting = action
            question.launch(Manifest.permission.CAMERA)
        }
    }
}

@Composable
fun CameraAccessDialog(onClose: () -> Unit) = AccessDialog(
    title = "Camera Access Needed",
    text = "To take photos and videos, allow Yak Yak to use the camera. In Settings, tap Permissions, then Camera.",
    onClose = onClose,
)

/** Once a permission was refused for good, only the phone's Settings can turn it on. */
@Composable
fun AccessDialog(title: String, text: String, onClose: () -> Unit) {
    val context = LocalContext.current
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(title) },
        text = { Text(text) },
        confirmButton = {
            TextButton(onClick = {
                onClose()
                openAppSettings(context)
            }) { Text("Open Settings") }
        },
        dismissButton = {
            TextButton(onClick = onClose) { Text("Cancel") }
        },
    )
}

private fun openAppSettings(context: Context) {
    val app = Uri.fromParts("package", context.packageName, null)
    runCatching { context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)) }
}
