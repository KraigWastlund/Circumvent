package com.ktw.circumvent.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.data.ChatBackgroundStore
import com.ktw.circumvent.data.MediaProcessor
import com.ktw.circumvent.data.PreparedMedia
import com.ktw.circumvent.model.BackgroundArea
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.util.MediaException
import com.ktw.circumvent.util.ThreadGlass
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.min

/** @property area The part to keep in view; null shows the center. */
class ShownBackground(val image: ImageBitmap, val area: BackgroundArea?)

/** A photo picked as a background: the file to upload, and the same as a picture. */
class PickedBackground(val jpeg: ByteArray, val image: ImageBitmap) {
    companion object {
        /** Prepared like a photo that is sent, so also without where it was taken. */
        suspend fun from(context: Context, uri: Uri): PickedBackground {
            val jpeg = (MediaProcessor(context).photo(uri).content as PreparedMedia.Content.Bytes).data
            val image = withContext(Dispatchers.Default) { ChatBackgroundStore.decodeImage(jpeg) }
            return PickedBackground(jpeg, image ?: throw MediaException.unreadable())
        }
    }
}

/** The chat's background, once it is on this phone. A replaced one stays until the new one is here. */
@Composable
internal fun rememberChatBackground(chat: Chat?): ShownBackground? {
    val store = ChatBackgroundStore.shared
    val path = chat?.backgroundPath
    var loaded by remember { mutableStateOf<Pair<String, ShownBackground>?>(null) }
    val currentArea = chat?.backgroundArea
    LaunchedEffect(chat?.id, path, currentArea) {
        if (chat == null) return@LaunchedEffect
        if (path == null) {
            loaded = null
            store.remove(chat.id)
            return@LaunchedEffect
        }
        var wait = 5_000L
        while (true) {
            store.image(path, chat.id)?.let {
                loaded = path to ShownBackground(it, currentArea)
                return@LaunchedEffect
            }
            delay(wait)
            wait = min(wait * 2, 60_000L)
        }
    }
    // Without waiting for the effect, so the chat doesn't open without its photo for a moment.
    val image = path?.let { loaded?.takeIf { it.first == path }?.second?.image ?: store.cached(path) }
    val current = remember(image, currentArea) { image?.let { ShownBackground(it, currentArea) } }
    return if (path == null) null else current ?: loaded?.second
}

/** The photo filling the space it gets, with the chosen area in view. */
@Composable
internal fun ChatBackgroundPhoto(background: ShownBackground, modifier: Modifier = Modifier) {
    val dimming = if (MaterialTheme.colorScheme.isDark) ThreadGlass.DARK_MODE_DIMMING.toFloat() else 0f
    val image = background.image
    Canvas(modifier.clipToBounds()) {
        val photo = image.areaSize
        val screen = BackgroundArea.Size(size.width.toDouble(), size.height.toDouble())
        if (screen.width <= 0 || screen.height <= 0) return@Canvas
        val shown = background.area?.visible(photo, screen) ?: BackgroundArea.centered(photo, screen)
        val width = screen.width / shown.width
        val height = screen.height / shown.height
        drawImage(
            image,
            dstOffset = IntOffset(floor(-shown.x * width).toInt(), floor(-shown.y * height).toInt()),
            // One more, so rounding never leaves a line without photo at the edge.
            dstSize = IntSize(ceil(width).toInt() + 1, ceil(height).toInt() + 1),
        )
        // Easier on the eyes in dark mode.
        if (dimming > 0) drawRect(Color.Black, alpha = dimming)
    }
}

private val ImageBitmap.areaSize get() = BackgroundArea.Size(width.toDouble(), height.toDouble())

/** Drag and pinch a picked photo into place, on the whole screen as in the chat. */
@Composable
internal fun BackgroundPositionScreen(
    image: ImageBitmap,
    onCancel: () -> Unit,
    /** Gets the chosen area; null if the photo was left centered. */
    onConfirm: (BackgroundArea?) -> Unit,
) {
    BackHandler(onBack = onCancel)
    var area by remember(image) { mutableStateOf<BackgroundArea?>(null) }
    Box(Modifier.fillMaxSize()) {
        ChatBackgroundPhoto(
            ShownBackground(image, area),
            Modifier
                .fillMaxSize()
                .pointerInput(image) {
                    detectTransformGestures { centroid, pan, zoom, _ ->
                        val photo = image.areaSize
                        val screen = BackgroundArea.Size(size.width.toDouble(), size.height.toDouble())
                        // Again for this screen: the phone may have been turned.
                        val start = area?.visible(photo, screen) ?: BackgroundArea.centered(photo, screen)
                        area = start.moved(
                            zoom = zoom.toDouble(),
                            anchorX = centroid.x / screen.width,
                            anchorY = centroid.y / screen.height,
                            dragX = pan.x / screen.width,
                            dragY = pan.y / screen.height,
                            photo = photo,
                            screen = screen,
                        )
                    }
                }
                .semantics { contentDescription = "Background photo. Pinch to zoom, drag to move." },
        )
        Column(
            Modifier.fillMaxSize().safeDrawingPadding().padding(16.dp),
            verticalArrangement = Arrangement.SpaceBetween,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Surface(shape = RoundedCornerShape(16.dp)) {
                Column(
                    Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(
                        "Move and Scale",
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.semantics { heading() },
                    )
                    Text(
                        "Drag to move, pinch to zoom.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            }
            Surface(shape = RoundedCornerShape(16.dp)) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    TextButton(onClick = onCancel) { Text("Cancel") }
                    Button(onClick = { onConfirm(area) }) { Text("Set Background") }
                }
            }
        }
    }
}

/** Choose, change or remove the background, in Chat info / Group info. */
@Composable
internal fun ChatBackgroundSection(
    hasBackground: Boolean,
    /** Null until it is on this phone. */
    background: ShownBackground?,
    isSaving: Boolean,
    onPicked: (Uri) -> Unit,
    onRemove: () -> Unit,
    onError: (String) -> Unit,
) {
    val library = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) onPicked(uri)
    }
    Column(Modifier.fillMaxWidth().padding(bottom = 16.dp)) {
        Text("Background", style = MaterialTheme.typography.titleMedium)
        Text(
            "Everyone in this chat sees the same background.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Row(
            Modifier.fillMaxWidth().padding(top = 4.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            TextButton(
                enabled = !isSaving,
                onClick = {
                    try {
                        library.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                    } catch (_: ActivityNotFoundException) {
                        onError("There's no app on this phone to choose a photo with.")
                    }
                },
            ) {
                Icon(Icons.Outlined.PhotoLibrary, contentDescription = null)
                Text(
                    if (hasBackground) "Change Background" else "Choose Background",
                    modifier = Modifier.padding(start = 8.dp),
                )
            }
            if (isSaving) {
                CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
            } else if (hasBackground && background != null) {
                ChatBackgroundPhoto(background, Modifier.size(36.dp, 48.dp).clip(RoundedCornerShape(6.dp)))
            }
        }
        if (hasBackground) {
            TextButton(onClick = onRemove, enabled = !isSaving) {
                Text(
                    "Remove Background",
                    color = MaterialTheme.colorScheme.error.copy(alpha = if (isSaving) 0.38f else 1f),
                )
            }
        }
    }
}
