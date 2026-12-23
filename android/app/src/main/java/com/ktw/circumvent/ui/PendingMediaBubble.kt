package com.ktw.circumvent.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.util.ImageSizing
import com.ktw.circumvent.util.MediaKind
import com.ktw.circumvent.util.PendingMedia

/** A photo, video or voice message on its way. Laid out like the message it becomes, so nothing moves then. */
@Composable
fun PendingMediaBubble(
    item: PendingMedia,
    voiceColors: BubbleColors,
    onRetry: () -> Unit,
    onDiscard: () -> Unit,
    /** Where the user's own messages start on the left; null where they are on the right (Bubbles). */
    leadingInset: Dp? = null,
) {
    val side = if (leadingInset == null) Alignment.End else Alignment.Start
    val failure = item.phase as? PendingMedia.Phase.Failed
    Column(Modifier.fillMaxWidth().padding(start = leadingInset ?: 0.dp), horizontalAlignment = side) {
        if (item.kind == MediaKind.AUDIO) PendingVoiceBubble(item, voiceColors) else PendingPicture(item)
        Column(Modifier.photoChip(opaque = failure != null), horizontalAlignment = side) {
            Text(
                item.statusText,
                style = MaterialTheme.typography.labelSmall,
                color = if (failure != null) {
                    MaterialTheme.colorScheme.error
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                },
                textAlign = if (leadingInset == null) TextAlign.End else TextAlign.Start,
                modifier = Modifier
                    .widthIn(max = 240.dp)
                    .semantics { if (failure != null) liveRegion = LiveRegionMode.Polite },
            )
            if (failure != null) {
                Row {
                    TextButton(onClick = onDiscard) { Text("Discard", color = MaterialTheme.colorScheme.error) }
                    if (failure.canRetry) TextButton(onClick = onRetry) { Text("Retry") }
                }
            }
        }
    }
}

@Composable
private fun PendingPicture(item: PendingMedia) {
    val size = ImageSizing.bubbleSize(item.width, item.height)
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(size.width.dp, size.height.dp)
            .clip(RoundedCornerShape(18.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .semantics { contentDescription = item.kind.previewText },
    ) {
        item.preview?.let {
            Image(
                it,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize().alpha(if (item.phase is PendingMedia.Phase.Failed) 0.5f else 0.75f),
            )
        }
        PhaseBadge(item.phase)
    }
}

@Composable
private fun PhaseBadge(phase: PendingMedia.Phase) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier.size(56.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape),
    ) {
        when (phase) {
            is PendingMedia.Phase.Failed ->
                Icon(Icons.Filled.ErrorOutline, contentDescription = null, tint = Color.White, modifier = Modifier.size(32.dp))
            is PendingMedia.Phase.Uploading -> CircularProgressIndicator(
                progress = { phase.progress.toFloat() },
                color = Color.White,
                trackColor = Color.White.copy(alpha = 0.3f),
                modifier = Modifier.size(36.dp),
            )
            PendingMedia.Phase.Preparing, PendingMedia.Phase.Sending ->
                CircularProgressIndicator(color = Color.White, modifier = Modifier.size(36.dp))
        }
    }
}
