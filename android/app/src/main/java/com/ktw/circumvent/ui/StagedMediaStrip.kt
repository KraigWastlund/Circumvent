package com.ktw.circumvent.ui

import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.data.MediaProcessor
import com.ktw.circumvent.util.MediaKind
import com.ktw.circumvent.util.StagedMedia

internal val StagedStripHeight = 88.dp

/** The photos and videos that go out with the next Send, above the message box. Nothing when there are none. */
@Composable
internal fun StagedMediaStrip(items: List<StagedMedia>, onRemove: (StagedMedia) -> Unit, modifier: Modifier = Modifier) {
    if (items.isEmpty()) return
    LazyRow(
        modifier.fillMaxWidth().height(StagedStripHeight),
        contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        itemsIndexed(items, key = { _, item -> item.source }) { index, item ->
            val name = "${item.kind.previewText} ${index + 1} of ${items.size}"
            Box(
                Modifier
                    .size(80.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(MaterialTheme.colorScheme.surfaceVariant)
                    .semantics { contentDescription = name },
                contentAlignment = Alignment.Center,
            ) {
                StagedThumbnail(item)
                Box(
                    Modifier
                        .align(Alignment.TopEnd)
                        // Easier to hit than the cross looks.
                        .size(48.dp)
                        .clickable(onClickLabel = "Remove", role = Role.Button) { onRemove(item) }
                        .padding(4.dp),
                    contentAlignment = Alignment.TopEnd,
                ) {
                    Icon(
                        Icons.Filled.Close,
                        contentDescription = "Remove $name",
                        tint = Color.White,
                        modifier = Modifier.size(24.dp).background(Color.Black.copy(alpha = 0.6f), CircleShape).padding(4.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun StagedThumbnail(item: StagedMedia) {
    val context = LocalContext.current.applicationContext
    val picture by produceState<ImageBitmap?>(null, item.source) {
        value = MediaProcessor(context).pickedThumbnail(Uri.parse(item.source), item.kind)?.asImageBitmap()
    }
    val image = picture
    if (image != null) {
        Image(image, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
    } else if (item.kind == MediaKind.IMAGE) {
        Icon(Icons.Outlined.Image, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    if (item.kind == MediaKind.VIDEO) {
        Icon(
            Icons.Filled.PlayArrow,
            contentDescription = null,
            tint = Color.White,
            modifier = Modifier.size(32.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape).padding(4.dp),
        )
    }
}
