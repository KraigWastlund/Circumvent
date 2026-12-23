package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.annotation.OptIn
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.lerp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.input.pointer.util.addPointerInputChange
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.toSize
import androidx.compose.ui.util.lerp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import com.ktw.circumvent.data.ChatMedia
import com.ktw.circumvent.util.MediaViewerTarget
import com.ktw.circumvent.util.PhotoSwipeDismiss
import com.ktw.circumvent.util.PhotoZoom
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * A photo or video over the whole screen. Drawn on top of the chat, which shows through again
 * while a photo is swiped away.
 */
@Composable
fun MediaViewer(target: MediaViewerTarget, onClose: () -> Unit) {
    // How far a swipe down has pulled the photo from its resting place, in pixels.
    var swipeOffset by remember(target.path) { mutableStateOf(Offset.Zero) }
    val density = LocalDensity.current
    val alpha = { PhotoSwipeDismiss.backgroundAlpha(swipeOffset.y / density.density) }

    BackHandler(onBack = onClose)
    LightSystemBarIcons()
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    LaunchedEffect(Unit) {
        focus.clearFocus()
        keyboard?.hide()
    }

    Box(
        Modifier
            .fillMaxSize()
            // Keeps touches away from the chat behind.
            .pointerInput(Unit) { detectTapGestures {} },
    ) {
        Box(Modifier.fillMaxSize().graphicsLayer { this.alpha = alpha() }.background(Color.Black))
        when (target) {
            is MediaViewerTarget.Photo -> ZoomablePhoto(
                target,
                swipeOffset = { swipeOffset },
                onSwipe = { swipeOffset = it },
                onSwipedAway = onClose,
            )
            is MediaViewerTarget.Video -> StorageVideo(target.path)
        }
        IconButton(
            onClick = onClose,
            colors = IconButtonDefaults.iconButtonColors(
                containerColor = Color(0xCC404040),
                contentColor = Color.White,
            ),
            modifier = Modifier
                .align(Alignment.TopEnd)
                .safeDrawingPadding()
                .padding(8.dp)
                .graphicsLayer { this.alpha = alpha() },
        ) {
            Icon(Icons.Filled.Close, contentDescription = "Close")
        }
    }
}

/** White clock and battery icons over the black background, put back on close. */
@Composable
private fun LightSystemBarIcons() {
    val window = LocalActivity.current?.window ?: return
    DisposableEffect(window) {
        val bars = WindowCompat.getInsetsController(window, window.decorView)
        val statusWasDark = bars.isAppearanceLightStatusBars
        val navigationWasDark = bars.isAppearanceLightNavigationBars
        bars.isAppearanceLightStatusBars = false
        bars.isAppearanceLightNavigationBars = false
        onDispose {
            bars.isAppearanceLightStatusBars = statusWasDark
            bars.isAppearanceLightNavigationBars = navigationWasDark
        }
    }
}

@Composable
private fun LoadProblem(text: String, onRetry: () -> Unit, modifier: Modifier = Modifier) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
        modifier = modifier
            .background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(16.dp))
            .padding(horizontal = 16.dp, vertical = 8.dp),
    ) {
        Text(text, color = Color.White, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        TextButton(onClick = onRetry) { Text("Try again", color = Color.White) }
    }
}

@Composable
private fun ZoomablePhoto(
    photo: MediaViewerTarget.Photo,
    swipeOffset: () -> Offset,
    onSwipe: (Offset) -> Unit,
    onSwipedAway: () -> Unit,
) {
    // The chat's small version shows until the full one is here.
    var image by remember(photo) {
        mutableStateOf(
            ChatMedia.cachedPhoto(photo.path, ChatMedia.Quality.FULL)
                ?: ChatMedia.cachedPhoto(photo.previewPath, ChatMedia.Quality.PREVIEW),
        )
    }
    var failed by remember(photo) { mutableStateOf(false) }
    var attempt by remember(photo) { mutableIntStateOf(0) }
    LaunchedEffect(photo, attempt) {
        failed = false
        val full = ChatMedia.photo(photo.path, ChatMedia.Quality.FULL)
        if (full != null) image = full else failed = true
    }

    val scope = rememberCoroutineScope()
    val currentOnSwipe by rememberUpdatedState(onSwipe)
    val currentOnSwipedAway by rememberUpdatedState(onSwipedAway)
    val gestures = remember(photo) {
        PhotoGestures(scope, image = { image }, onSwipe = { currentOnSwipe(it) }, onSwipedAway = { currentOnSwipedAway() })
    }

    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxSize()
            // The whole screen takes gestures, including the black bars around the photo. Taps come
            // first in the chain so drags and pinches, handled further in, can cancel them.
            .pointerInput(gestures) {
                detectTapGestures(onDoubleTap = { gestures.toggleZoom(it, size.toSize()) })
            }
            .pointerInput(gestures) { with(gestures) { detectDragAndPinch() } },
    ) {
        image?.let {
            Image(
                it,
                contentDescription = "Photo",
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        val zoom = gestures.zoom
                        val moved = zoom.offset + swipeOffset()
                        scaleX = zoom.scale
                        scaleY = zoom.scale
                        translationX = moved.x
                        translationY = moved.y
                    },
            )
        }
        when {
            failed && image == null -> LoadProblem("Couldn't load photo", onRetry = { attempt++ })
            failed -> LoadProblem(
                "Couldn't load the full-size photo",
                onRetry = { attempt++ },
                modifier = Modifier.align(Alignment.BottomCenter).safeDrawingPadding().padding(16.dp),
            )
            image == null -> CircularProgressIndicator(color = Color.White)
        }
    }
}

private class PhotoGestures(
    private val scope: CoroutineScope,
    private val image: () -> ImageBitmap?,
    private val onSwipe: (Offset) -> Unit,
    private val onSwipedAway: () -> Unit,
) {
    /** What the current drag does. Chosen when it starts so it can't change meaning midway. */
    private enum class Mode { TRANSFORM, SWIPE_AWAY, IGNORED }

    var zoom by mutableStateOf(PhotoZoom())
        private set
    private var swipe = Offset.Zero
    private var isLeaving = false
    private var zoomAnimation: Job? = null
    private var swipeAnimation: Job? = null

    private fun photoSize(): Size? = image()?.let { Size(it.width.toFloat(), it.height.toFloat()) }

    fun toggleZoom(tap: Offset, screen: Size) {
        val photo = photoSize() ?: return
        if (isLeaving) return
        val start = zoom
        val end = start.toggled(tap, photo, screen)
        zoomAnimation?.cancel()
        zoomAnimation = scope.launch {
            animate(0f, 1f, animationSpec = tween(200)) { value, _ ->
                zoom = PhotoZoom(lerp(start.scale, end.scale, value), lerp(start.offset, end.offset, value))
            }
        }
    }

    suspend fun PointerInputScope.detectDragAndPinch() = awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false)
        if (isLeaving) return@awaitEachGesture
        var mode: Mode? = null
        var drag = Offset.Zero
        var cancelled = false
        val tracker = VelocityTracker()
        while (true) {
            val event = awaitPointerEvent()
            val pressed = event.changes.count { it.pressed }
            if (pressed == 0) {
                // The system took the gesture over, so letting go here decides nothing.
                cancelled = event.changes.any { it.isConsumed }
                break
            }
            if (pressed > 1 && mode != Mode.TRANSFORM) {
                // A second finger landed: this is a zoom, not a swipe.
                mode = Mode.TRANSFORM
                zoomAnimation?.cancel()
                springBack()
            } else if (mode == null) {
                drag += event.changes.first { it.pressed }.positionChange()
                if (drag.getDistance() > viewConfiguration.touchSlop) {
                    mode = when {
                        zoom.scale > 1f -> Mode.TRANSFORM
                        PhotoSwipeDismiss.shouldBegin(drag, zoom.scale) -> Mode.SWIPE_AWAY
                        else -> Mode.IGNORED
                    }
                    if (mode == Mode.TRANSFORM) zoomAnimation?.cancel()
                    if (mode == Mode.SWIPE_AWAY) swipeAnimation?.cancel()
                }
            } else if (mode == Mode.SWIPE_AWAY) {
                drag += event.changes.first { it.pressed }.positionChange()
            }
            when (mode) {
                Mode.TRANSFORM -> photoSize()?.let { photo ->
                    val centroid = event.calculateCentroid(useCurrent = false)
                    if (centroid != Offset.Unspecified) {
                        zoom = zoom.transformed(event.calculateZoom(), centroid, event.calculatePan(), photo, size.toSize())
                    }
                }
                Mode.SWIPE_AWAY -> moveTo(Offset(drag.x, drag.y.coerceAtLeast(0f)))
                Mode.IGNORED, null -> Unit
            }
            event.changes.firstOrNull { it.pressed }?.let(tracker::addPointerInputChange)
            if (mode != null) event.changes.forEach { it.consume() }
        }
        val velocity = tracker.calculateVelocity().y
        if (mode == Mode.SWIPE_AWAY && !cancelled &&
            PhotoSwipeDismiss.shouldDismiss(drag.y / density, velocity / density)
        ) {
            leave(size.height * 1.2f)
        } else {
            springBack()
        }
    }

    private fun moveTo(offset: Offset) {
        swipe = offset
        onSwipe(offset)
    }

    private fun springBack() {
        if (swipe == Offset.Zero) return
        val start = swipe
        swipeAnimation?.cancel()
        swipeAnimation = scope.launch {
            animate(1f, 0f, animationSpec = spring(dampingRatio = 0.8f, stiffness = 440f)) { value, _ ->
                moveTo(start * value)
            }
        }
    }

    /** Carries the photo off the bottom of the screen, then closes the viewer. */
    private fun leave(distance: Float) {
        isLeaving = true
        val start = swipe
        swipeAnimation?.cancel()
        swipeAnimation = scope.launch {
            animate(start.y, maxOf(distance, start.y), animationSpec = tween(200)) { value, _ ->
                moveTo(Offset(start.x, value))
            }
            onSwipedAway()
        }
    }
}

@Composable
private fun StorageVideo(path: String) {
    var uri by remember(path) { mutableStateOf<android.net.Uri?>(null) }
    var failed by remember(path) { mutableStateOf(false) }
    var attempt by remember(path) { mutableIntStateOf(0) }
    // Kept when the phone is turned.
    var positionMs by rememberSaveable(path) { mutableLongStateOf(0L) }
    var isPlaying by rememberSaveable(path) { mutableStateOf(true) }
    LaunchedEffect(path, attempt) {
        failed = false
        uri = ChatMedia.videoUri(path)
        failed = uri == null
    }

    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val source = uri
        when {
            failed -> LoadProblem("Couldn't load video", onRetry = {
                uri = null
                attempt++
            })
            source == null -> CircularProgressIndicator(color = Color.White)
            else -> VideoPlayer(
                source,
                startMs = positionMs,
                startPlaying = isPlaying,
                onPaused = { position, playing ->
                    positionMs = position
                    isPlaying = playing
                },
                onError = { position ->
                    positionMs = position
                    failed = true
                },
            )
        }
    }
}

@OptIn(UnstableApi::class)
@Composable
private fun VideoPlayer(
    uri: android.net.Uri,
    startMs: Long,
    startPlaying: Boolean,
    /** The app is going to the background or the phone is being turned. */
    onPaused: (positionMs: Long, playing: Boolean) -> Unit,
    onError: (positionMs: Long) -> Unit,
) {
    val context = LocalContext.current
    val currentOnError by rememberUpdatedState(onError)
    val player = remember(uri) {
        // Pauses other apps' sound, and pauses itself when headphones are unplugged.
        val audio = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()
        ExoPlayer.Builder(context.applicationContext)
            .setAudioAttributes(audio, true)
            .setHandleAudioBecomingNoisy(true)
            .build()
    }
    var keepScreenOn by remember { mutableStateOf(false) }

    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                keepScreenOn = isPlaying
            }

            override fun onPlayerError(error: PlaybackException) = currentOnError(player.currentPosition)
        }
        player.addListener(listener)
        player.setMediaItem(MediaItem.fromUri(uri), startMs)
        player.playWhenReady = startPlaying
        player.prepare()
        // Also stops the sound.
        onDispose { player.release() }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { onPaused(player.currentPosition, player.playWhenReady) }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { player.pause() }

    AndroidView(
        factory = {
            PlayerView(it).apply {
                setShowPreviousButton(false)
                setShowNextButton(false)
                setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING)
            }
        },
        update = {
            it.player = player
            it.keepScreenOn = keepScreenOn
        },
        onRelease = { it.player = null },
        modifier = Modifier.fillMaxSize().safeDrawingPadding(),
    )
}
