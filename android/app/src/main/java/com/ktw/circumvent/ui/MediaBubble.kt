package com.ktw.circumvent.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.BrokenImage
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.data.ChatMedia
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.util.ImageSizing
import com.ktw.circumvent.util.MediaDuration
import com.ktw.circumvent.util.MediaViewerTarget

/** A photo or video in the chat. Its size is known before it loads, so the chat doesn't jump. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MediaBubble(
    message: Message,
    media: MediaViewerTarget,
    onOpen: () -> Unit,
    onLongPress: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val isVideo = media is MediaViewerTarget.Video
    val size = ImageSizing.bubbleSize(message.width, message.height)
    val preview = media.previewPath
    var image by remember(preview) {
        mutableStateOf(preview?.let { ChatMedia.cachedPhoto(it, ChatMedia.Quality.PREVIEW) })
    }
    var failed by remember(preview) { mutableStateOf(false) }
    var attempt by remember(preview) { mutableIntStateOf(0) }
    LaunchedEffect(preview, attempt) {
        if (preview == null || image != null) return@LaunchedEffect
        failed = false
        image = ChatMedia.photo(preview, ChatMedia.Quality.PREVIEW)
        failed = image == null
    }

    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            // Smaller, in the same shape, where a thread style leaves less room.
            .widthIn(max = size.width.dp)
            .aspectRatio(size.width.toFloat() / size.height)
            .clip(RoundedCornerShape(18.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .combinedClickable(
                onClickLabel = "Open full screen",
                onLongClickLabel = "React",
                onClick = {
                    if (failed) attempt++
                    onOpen()
                },
                onLongClick = onLongPress,
            )
            .semantics {
                contentDescription = when {
                    isVideo -> "Video"
                    failed -> "Photo, couldn't load"
                    else -> "Photo"
                }
            },
    ) {
        image?.let {
            Image(it, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        }
        when {
            isVideo -> VideoBadge(message.durationSeconds)
            failed -> Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier.padding(8.dp),
            ) {
                Icon(
                    Icons.Outlined.BrokenImage,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text(
                    "Couldn't load photo",
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
            image == null -> CircularProgressIndicator(Modifier.size(28.dp))
        }
    }
}

@Composable
private fun VideoBadge(durationSeconds: Double?) {
    Box(Modifier.fillMaxSize()) {
        Icon(
            Icons.Filled.PlayArrow,
            contentDescription = null,
            tint = Color.White,
            modifier = Modifier
                .align(Alignment.Center)
                .background(Color.Black.copy(alpha = 0.5f), CircleShape)
                .padding(8.dp)
                .size(32.dp),
        )
        durationSeconds?.let {
            Text(
                MediaDuration.label(it),
                style = MaterialTheme.typography.labelSmall,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(8.dp)
                    .background(Color.Black.copy(alpha = 0.6f), CircleShape)
                    .padding(horizontal = 6.dp, vertical = 2.dp),
            )
        }
    }
}
