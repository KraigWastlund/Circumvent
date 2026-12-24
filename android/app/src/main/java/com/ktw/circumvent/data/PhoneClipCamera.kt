package com.ktw.circumvent.data

import android.annotation.SuppressLint
import android.content.Context
import androidx.annotation.OptIn
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.ExperimentalPersistentRecording
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LiveData
import androidx.lifecycle.Observer
import com.ktw.circumvent.util.MediaLimits
import java.io.File

/** Films with CameraX, which can switch cameras during a recording. */
class PhoneClipCamera(private val context: Context, private val screen: LifecycleOwner) : ClipCamera {
    private var session: PhoneClipSession? = null

    /** Where the user sees what is being recorded. */
    var previewSurface: Preview.SurfaceProvider? = null
        set(value) {
            field = value
            session?.showOn(value)
        }

    override fun open(file: File, withSound: Boolean, listener: ClipCamera.Listener): ClipCamera.Session? {
        val focus = RecordingFocus(context) { listener.onInterrupted() }
        if (!focus.take()) return null
        return PhoneClipSession(context, screen, file, withSound, focus, listener).also {
            session = it
            it.showOn(previewSurface)
        }
    }
}

private class PhoneClipSession(
    private val context: Context,
    private val screen: LifecycleOwner,
    private val file: File,
    private val withSound: Boolean,
    private val focus: RecordingFocus,
    private val listener: ClipCamera.Listener,
) : ClipCamera.Session {
    private val mainThread = ContextCompat.getMainExecutor(context)
    private val preview = Preview.Builder()
        .setResolutionSelector(
            ResolutionSelector.Builder()
                .setAspectRatioStrategy(AspectRatioStrategy.RATIO_16_9_FALLBACK_AUTO_STRATEGY)
                .build(),
        )
        .build()
    private val recorder = Recorder.Builder()
        .setQualitySelector(
            QualitySelector.fromOrderedList(
                listOf(Quality.HD, Quality.SD),
                FallbackStrategy.higherQualityOrLowerThan(Quality.SD),
            ),
        )
        .build()
    private val video = VideoCapture.withOutput(recorder)

    private var provider: ProcessCameraProvider? = null
    private var recording: Recording? = null
    private var isFront = true
    private var canFlip = false
    private var isFlipping = false

    /** Finished or discarded. */
    private var isOver = false

    init {
        val loading = ProcessCameraProvider.getInstance(context)
        loading.addListener({ if (!isOver) attempt { begin(loading.get()) } }, mainThread)
    }

    fun showOn(surface: Preview.SurfaceProvider?) {
        preview.surfaceProvider = surface
    }

    // The caller has asked for the permission.
    @SuppressLint("MissingPermission")
    @OptIn(ExperimentalPersistentRecording::class)
    private fun begin(provider: ProcessCameraProvider) {
        this.provider = provider
        isFront = provider.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA)
        canFlip = isFront && provider.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)
        bind(provider)
        val options = FileOutputOptions.Builder(file)
            .setDurationLimitMillis(MediaLimits.MAX_CLIP_SECONDS * 1000L)
            .build()
        recording = recorder.prepareRecording(context, options)
            .run { if (withSound) withAudioEnabled() else this }
            // Goes on when the camera is switched.
            .asPersistentRecording()
            .start(mainThread, ::onEvent)
    }

    private fun bind(provider: ProcessCameraProvider) = provider.bindToLifecycle(
        screen,
        if (isFront) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA,
        preview,
        video,
    )

    private fun onEvent(event: VideoRecordEvent) {
        when (event) {
            is VideoRecordEvent.Finalize -> {
                val isComplete = event.error == VideoRecordEvent.Finalize.ERROR_NONE ||
                    event.error == VideoRecordEvent.Finalize.ERROR_DURATION_LIMIT_REACHED
                if (isOver) file.delete() else end(isComplete)
            }
            is VideoRecordEvent.Start -> if (!isOver) listener.onStarted(canFlip)
            is VideoRecordEvent.Status ->
                if (!isOver) listener.onProgress(event.recordingStats.recordedDurationNanos / 1e9)
        }
    }

    override fun flip() {
        val provider = provider ?: return
        val recording = recording ?: return
        if (!canFlip || isFlipping || isOver) return
        isFlipping = true
        // Otherwise the sound would go on over a frozen picture.
        recording.pause()
        // Not right away: the listener isn't called from within here.
        mainThread.execute {
            if (isOver) return@execute
            attempt {
                provider.unbind(preview, video)
                isFront = !isFront
                whenOpen(bind(provider).cameraInfo.cameraState) {
                    isFlipping = false
                    if (!isOver) recording.resume()
                }
            }
        }
    }

    private fun whenOpen(state: LiveData<CameraState>, action: () -> Unit) {
        state.observe(screen, object : Observer<CameraState> {
            override fun onChanged(value: CameraState) {
                if (value.type != CameraState.Type.OPEN) return
                state.removeObserver(this)
                action()
            }
        })
    }

    override fun stop() {
        recording?.stop()
    }

    override fun discard() {
        if (isOver) return
        letGo()
        // Its file is deleted once it is no longer written to.
        recording?.stop() ?: file.delete()
    }

    /** No such camera, or it can't be used. */
    private fun attempt(action: () -> Unit) {
        try {
            action()
        } catch (_: Exception) {
            recording?.stop()
            end(isComplete = false)
        }
    }

    private fun end(isComplete: Boolean) {
        letGo()
        listener.onFinished(isComplete)
    }

    private fun letGo() {
        isOver = true
        focus.letGo()
        provider?.unbind(preview, video)
    }
}
