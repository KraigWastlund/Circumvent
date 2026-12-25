package com.ktw.circumvent.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.ImageDecoder
import android.graphics.Movie
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.drawable.Animatable
import android.graphics.drawable.AnimatedImageDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import android.os.SystemClock
import android.view.View
import android.widget.ImageView
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Refresh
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
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.ktw.circumvent.data.GifFiles
import com.ktw.circumvent.model.GifAttachment
import com.ktw.circumvent.util.ImageSizing
import java.nio.ByteBuffer
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** A GIF being loaded and then played. */
class GifImageState(cached: Boolean) {
    internal var drawable by mutableStateOf<Drawable?>(null)
    internal var isLoading by mutableStateOf(!cached)
    internal var attempt by mutableIntStateOf(0)
    var failed by mutableStateOf(false)
        internal set

    fun tryAgain() {
        attempt++
    }
}

@Composable
fun rememberGifImage(url: String): GifImageState {
    val state = remember(url) { GifImageState(cached = GifFiles.cached(url) != null) }
    LaunchedEffect(state, state.attempt) {
        if (state.drawable != null) return@LaunchedEffect
        if (state.failed) state.isLoading = true
        state.failed = false
        val data = GifFiles.load(url)
        state.drawable = data?.let { withContext(Dispatchers.Default) { decodeGif(it) } }
        state.failed = state.drawable == null
        state.isLoading = false
    }
    return state
}

/** Fills its space with the GIF, playing over and over. */
@Composable
fun GifImage(state: GifImageState, modifier: Modifier = Modifier) {
    Box(modifier.background(MaterialTheme.colorScheme.surfaceVariant), contentAlignment = Alignment.Center) {
        val drawable = state.drawable
        when {
            drawable != null -> AndroidView(
                factory = { context ->
                    ImageView(context).apply {
                        scaleType = ImageView.ScaleType.CENTER_CROP
                        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                    }
                },
                update = { view -> view.play(drawable) },
                onRelease = { view -> view.play(null) },
                modifier = Modifier.fillMaxSize(),
            )
            state.failed -> Icon(
                Icons.Filled.Refresh,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            state.isLoading -> CircularProgressIndicator(Modifier.size(28.dp))
        }
    }
}

/** A GIF in the chat. Tap to try again if it didn't load. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun GifBubble(gif: GifAttachment, onLongPress: () -> Unit, modifier: Modifier = Modifier) {
    val size = ImageSizing.bubbleSize(gif.width, gif.height)
    val image = rememberGifImage(gif.url)
    Box(
        modifier = modifier
            // Smaller, in the same shape, where a thread style leaves less room.
            .widthIn(max = size.width.dp)
            .aspectRatio(size.width.toFloat() / size.height)
            .clip(RoundedCornerShape(18.dp))
            .combinedClickable(
                onClickLabel = if (image.failed) "Try again" else null,
                onLongClickLabel = "React",
                onClick = { if (image.failed) image.tryAgain() },
                onLongClick = onLongPress,
            )
            .semantics {
                val name = gif.title?.let { "GIF: $it" } ?: "GIF"
                contentDescription = if (image.failed) "$name, couldn't load" else name
            },
    ) {
        GifImage(image, Modifier.fillMaxSize())
        Text(
            "KLIPY",
            fontSize = 9.sp,
            lineHeight = 11.sp,
            fontWeight = FontWeight.Bold,
            color = Color.White,
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .padding(8.dp)
                .background(Color.Black.copy(alpha = 0.45f), CircleShape)
                .padding(horizontal = 5.dp, vertical = 2.dp)
                .clearAndSetSemantics {},
        )
    }
}

private fun ImageView.play(next: Drawable?) {
    val current = drawable
    if (current === next) return
    (current as? Animatable)?.stop()
    setImageDrawable(next)
    (next as? Animatable)?.start()
}

/** Longest edge to decode at; no GIF is shown larger. */
private const val MAX_PIXELS = 1000

/** Null if [data] isn't a picture. Frames are decoded while playing, so long GIFs don't fill memory. */
private fun decodeGif(data: ByteArray): Drawable? = try {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        ImageDecoder.decodeDrawable(ImageDecoder.createSource(ByteBuffer.wrap(data))) { decoder, info, _ ->
            val scale = ImageSizing.fittingScale(info.size.width, info.size.height, MAX_PIXELS)
            if (scale < 1) {
                decoder.setTargetSize(
                    (info.size.width * scale).roundToInt().coerceAtLeast(1),
                    (info.size.height * scale).roundToInt().coerceAtLeast(1),
                )
            }
        }.also { if (it is AnimatedImageDrawable) it.repeatCount = AnimatedImageDrawable.REPEAT_INFINITE }
    } else {
        @Suppress("DEPRECATION")
        Movie.decodeByteArray(data, 0, data.size)?.takeIf { it.width() > 0 && it.height() > 0 }?.let(::MovieDrawable)
    }
} catch (_: Exception) {
    null
}

/** Plays a GIF on Android 8, which has no [AnimatedImageDrawable]. */
@Suppress("DEPRECATION")
private class MovieDrawable(private val movie: Movie) : Drawable(), Animatable {
    // Movie can't draw on the screen's hardware canvas.
    private val frame = Bitmap.createBitmap(movie.width(), movie.height(), Bitmap.Config.ARGB_8888)
    private val frameCanvas = Canvas(frame)
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val nextFrame = Runnable { invalidateSelf() }
    private var startedAt = 0L
    private var running = false

    override fun draw(canvas: Canvas) {
        val now = SystemClock.uptimeMillis()
        val duration = movie.duration()
        movie.setTime(if (duration > 0) ((now - startedAt) % duration).toInt() else 0)
        frame.eraseColor(android.graphics.Color.TRANSPARENT)
        movie.draw(frameCanvas, 0f, 0f)
        canvas.drawBitmap(frame, null, bounds, paint)
        if (running && duration > 0) scheduleSelf(nextFrame, now + FRAME_MS)
    }

    override fun start() {
        if (running) return
        running = true
        startedAt = SystemClock.uptimeMillis()
        invalidateSelf()
    }

    override fun stop() {
        running = false
        unscheduleSelf(nextFrame)
    }

    override fun isRunning() = running
    override fun getIntrinsicWidth() = movie.width()
    override fun getIntrinsicHeight() = movie.height()
    override fun setAlpha(alpha: Int) {
        paint.alpha = alpha
    }
    override fun setColorFilter(colorFilter: ColorFilter?) {
        paint.colorFilter = colorFilter
    }

    @Deprecated("Deprecated in Java")
    override fun getOpacity() = PixelFormat.TRANSLUCENT

    private companion object {
        const val FRAME_MS = 40L
    }
}
