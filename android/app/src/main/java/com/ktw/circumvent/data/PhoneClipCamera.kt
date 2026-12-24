package com.ktw.circumvent.data

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import androidx.annotation.OptIn
import androidx.camera.camera2.interop.Camera2CameraInfo
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.core.AspectRatio
import androidx.camera.core.CameraInfo
import androidx.camera.core.CameraSelector
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.lifecycle.ProcessCameraProvider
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
import com.ktw.circumvent.util.MediaLimits
import com.ktw.circumvent.util.VideoQuality
import java.io.File

/** Films with CameraX, only ever with the front camera. */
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
    private var video: VideoCapture<Recorder>? = null
    private var provider: ProcessCameraProvider? = null
    private var recording: Recording? = null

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
    private fun begin(provider: ProcessCameraProvider) {
        this.provider = provider
        val recorder = recorder(provider.getCameraInfo(CameraSelector.DEFAULT_FRONT_CAMERA))
        val video = VideoCapture.withOutput(recorder).also { this.video = it }
        provider.bindToLifecycle(screen, CameraSelector.DEFAULT_FRONT_CAMERA, preview, video)
        val options = FileOutputOptions.Builder(file)
            .setDurationLimitMillis(MediaLimits.MAX_CLIP_SECONDS * 1000L)
            .build()
        recording = recorder.prepareRecording(context, options)
            .run { if (withSound) withAudioEnabled() else this }
            .start(mainThread, ::onEvent)
    }

    /** Small enough to send as it is; see `MediaProcessor.recordedClip`. */
    private fun recorder(camera: CameraInfo) = Recorder.Builder()
        .setQualitySelector(
            QualitySelector.from(Quality.SD, FallbackStrategy.higherQualityOrLowerThan(Quality.SD)),
        )
        .setTargetVideoEncodingBitRate(VideoQuality.CLIP.bitrate)
        .apply { if (hasWide480p(camera)) setAspectRatio(AspectRatio.RATIO_16_9) }
        .build()

    /**
     * Whether it films 480p in the shape of the preview. When it doesn't, asking for that shape could
     * give 360p; without it, every phone has a 480p that is a little less narrow.
     */
    @OptIn(ExperimentalCamera2Interop::class)
    private fun hasWide480p(camera: CameraInfo): Boolean = runCatching {
        Camera2CameraInfo.from(camera)
            .getCameraCharacteristic(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?.getOutputSizes(SurfaceTexture::class.java)
            ?.any { it.height == 480 && it.width in 848..864 }
    }.getOrNull() ?: false

    private fun onEvent(event: VideoRecordEvent) {
        when (event) {
            is VideoRecordEvent.Finalize -> {
                val isComplete = event.error == VideoRecordEvent.Finalize.ERROR_NONE ||
                    event.error == VideoRecordEvent.Finalize.ERROR_DURATION_LIMIT_REACHED
                if (isOver) file.delete() else end(isComplete)
            }
            is VideoRecordEvent.Start -> if (!isOver) listener.onStarted()
            is VideoRecordEvent.Status ->
                if (!isOver) listener.onProgress(event.recordingStats.recordedDurationNanos / 1e9)
        }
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
        provider?.unbind(*listOfNotNull(preview, video).toTypedArray())
    }
}
