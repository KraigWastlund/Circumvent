package com.ktw.circumvent.ui

import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.ktw.circumvent.util.PhotoCrop
import kotlin.math.min
import kotlin.math.roundToInt

/** Full-screen "Move and Scale": pinch to zoom and drag to place the photo in the circle. */
@Composable
fun ProfilePhotoCropDialog(photo: Bitmap, onCancel: () -> Unit, onConfirm: (PhotoCrop.Square) -> Unit) {
    val image = remember(photo) { photo.asImageBitmap() }
    var crop by remember(photo) { mutableStateOf(PhotoCrop(photo.width, photo.height)) }
    val margin = with(LocalDensity.current) { 32.dp.toPx() }

    Dialog(
        onDismissRequest = onCancel,
        properties = DialogProperties(
            dismissOnClickOutside = false,
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Column(
            modifier = Modifier.fillMaxSize().background(Color.Black).safeDrawingPadding(),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                "Move and Scale",
                style = MaterialTheme.typography.titleMedium,
                color = Color.White,
                modifier = Modifier.padding(vertical = 16.dp),
            )
            Canvas(
                Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .clipToBounds()
                    .onSizeChanged { crop = crop.withDiameter(min(it.width, it.height) - margin) }
                    .pointerInput(photo) {
                        detectTransformGestures { centroid, pan, zoom, _ ->
                            crop = crop.transformed(
                                panX = pan.x,
                                panY = pan.y,
                                zoomBy = zoom,
                                aroundX = centroid.x - size.width / 2f,
                                aroundY = centroid.y - size.height / 2f,
                            )
                        }
                    }
                    .semantics { contentDescription = "Photo crop area. Pinch to zoom, drag to move." },
            ) {
                val width = image.width * crop.scale
                val height = image.height * crop.scale
                drawImage(
                    image = image,
                    dstOffset = IntOffset(
                        (center.x + crop.offsetX - width / 2).roundToInt(),
                        (center.y + crop.offsetY - height / 2).roundToInt(),
                    ),
                    dstSize = IntSize(width.roundToInt(), height.roundToInt()),
                    filterQuality = FilterQuality.Medium,
                )
                val aroundCircle = Path().apply {
                    fillType = PathFillType.EvenOdd
                    addRect(Rect(0f, 0f, size.width, size.height))
                    addOval(Rect(center, crop.diameter / 2))
                }
                drawPath(aroundCircle, Color.Black.copy(alpha = 0.6f))
                drawCircle(
                    Color.White.copy(alpha = 0.9f),
                    radius = crop.diameter / 2,
                    style = Stroke(1.5.dp.toPx()),
                )
            }
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                TextButton(onClick = onCancel) { Text("Cancel", color = Color.White) }
                TextButton(onClick = { onConfirm(crop.square()) }) {
                    Text("Use Photo", color = Color.White, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}
