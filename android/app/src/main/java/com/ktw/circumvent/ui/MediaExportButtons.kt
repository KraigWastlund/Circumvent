package com.ktw.circumvent.ui

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.ktw.circumvent.util.ExportedMedia
import com.ktw.circumvent.util.MediaViewerTarget
import java.io.File

/** Save and Share for the photo or video in the full-screen viewer. */
@Composable
fun MediaExportButtons(target: MediaViewerTarget, modifier: Modifier = Modifier) {
    val exporter: MediaExporter =
        viewModel(key = "export ${target.path}", factory = MediaExporter.factory(target))
    val activity by exporter.activity.collectAsStateWithLifecycle()
    // Not collected in the background, where Android wouldn't open the share sheet.
    val fileToShare by exporter.fileToShare.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val window = LocalActivity.current

    val save = rememberGallerySave(onDenied = exporter::onSavingNotAllowed, onAllowed = exporter::save)
    LaunchedEffect(fileToShare) {
        val file = fileToShare ?: return@LaunchedEffect
        try {
            context.startActivity(shareIntent(context, file, exporter.media))
            exporter.onShareSheetOpened()
        } catch (_: ActivityNotFoundException) {
            exporter.onShareSheetFailed()
        }
    }
    DisposableEffect(exporter) {
        // Turning the phone isn't closing the viewer.
        onDispose { if (window?.isChangingConfigurations != true) exporter.onViewerClosed() }
    }

    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        ViewerButton(
            Icons.Filled.Download,
            label = "Save",
            busyLabel = "Saving",
            isBusy = activity == MediaExporter.Activity.SAVING,
            enabled = activity == null,
            onClick = save,
        )
        ViewerButton(
            Icons.Filled.Share,
            label = "Share",
            busyLabel = "Getting ready to share",
            isBusy = activity == MediaExporter.Activity.PREPARING_SHARE,
            enabled = activity == null,
            onClick = exporter::share,
        )
    }
}

/** A round button that is readable over any photo. */
@Composable
fun ViewerButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    isBusy: Boolean = false,
    busyLabel: String = label,
) {
    IconButton(
        onClick = onClick,
        enabled = enabled,
        colors = IconButtonDefaults.iconButtonColors(
            containerColor = Color(0xCC404040),
            contentColor = Color.White,
            disabledContainerColor = Color(0xCC404040),
            disabledContentColor = Color.White.copy(alpha = 0.5f),
        ),
        modifier = modifier,
    ) {
        if (isBusy) {
            CircularProgressIndicator(
                color = Color.White,
                strokeWidth = 2.dp,
                modifier = Modifier.size(20.dp).semantics { contentDescription = busyLabel },
            )
        } else {
            Icon(icon, contentDescription = label)
        }
    }
}

/** For a save button's tap: calls [onAllowed], after asking for permission where Android wants that. */
@Composable
internal fun rememberGallerySave(onDenied: () -> Unit, onAllowed: () -> Unit): () -> Unit {
    val context = LocalContext.current
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { isAllowed ->
        if (isAllowed) onAllowed() else onDenied()
    }
    return {
        if (canAddToGallery(context)) onAllowed() else ask.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
    }
}

/** Android 10 and newer let every app add to the gallery. */
private fun canAddToGallery(context: Context): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
        PackageManager.PERMISSION_GRANTED

private fun shareIntent(context: Context, file: File, media: ExportedMedia): Intent {
    val uri = shareableUri(context, file)
    val send = Intent(Intent.ACTION_SEND)
        .setType(media.contentType)
        .putExtra(Intent.EXTRA_STREAM, uri)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    // Lets the share sheet itself read the file, for its preview.
    send.clipData = ClipData.newUri(context.contentResolver, media.shareName, uri)
    return Intent.createChooser(send, null)
}
