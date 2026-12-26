package com.ktw.circumvent.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.util.Size
import androidx.annotation.OptIn
import androidx.compose.ui.graphics.asImageBitmap
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.Metadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.muxer.Muxer
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.DefaultMuxer
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import com.ktw.circumvent.util.ClipFormat
import com.ktw.circumvent.util.ImageSizing
import com.ktw.circumvent.util.MediaException
import com.ktw.circumvent.util.MediaKind
import com.ktw.circumvent.util.MediaLimits
import com.ktw.circumvent.util.VideoQuality
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Makes picked photos and videos small enough to send, without where they were taken. */
class MediaProcessor(private val context: Context) {
    private val folder = File(context.cacheDir, "outgoing-media")

    fun deleteTemporaryFiles() {
        folder.deleteRecursively()
    }

    /** An upright JPEG. It is drawn anew, so nothing else from the original file is kept. */
    suspend fun photo(source: Uri): PreparedMedia = withContext(Dispatchers.IO) {
        val copy = newFile("photo")
        try {
            val input = context.contentResolver.openInputStream(source) ?: throw MediaException.unreadable()
            input.use { from -> copy.outputStream().use { from.copyTo(it) } }
            if (copy.length() == 0L) throw MediaException.empty()
            val photo = ProfilePhotoProcessor.decodeUpright(copy) { width, height ->
                ImageSizing.fittingScale(width, height, MediaLimits.IMAGE_MAX_PIXELS)
            }
            val opaque = opaque(photo)
            val jpeg = PHOTO_QUALITIES.firstNotNullOfOrNull { quality ->
                jpeg(opaque, quality).takeIf { it.size < MediaLimits.IMAGE_MAX_BYTES }
            } ?: throw MediaException.tooLarge(MediaKind.IMAGE)
            val thumbnail = thumbnail(opaque)
            PreparedMedia(
                content = PreparedMedia.Content.Bytes(jpeg),
                sizeBytes = jpeg.size.toLong(),
                width = opaque.width,
                height = opaque.height,
                thumbnail = jpeg(thumbnail, THUMBNAIL_QUALITY),
                preview = thumbnail.asImageBitmap(),
            )
        } catch (error: IOException) {
            throw MediaException.unreadable(error)
        } catch (error: SecurityException) {
            throw MediaException.unreadable(error)
        } finally {
            copy.delete()
        }
    }

    /** A small picture of something that was picked, for the message box. Null when there is none. */
    suspend fun pickedThumbnail(source: Uri, kind: MediaKind): Bitmap? = withContext(Dispatchers.IO) {
        try {
            systemThumbnail(source) ?: if (kind == MediaKind.VIDEO) firstFrame(source) else smallPhoto(source)
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            // Sending it says what is wrong.
            null
        }
    }

    private fun systemThumbnail(source: Uri): Bitmap? {
        if (Build.VERSION.SDK_INT < 29) return null
        val size = Size(PICKED_THUMBNAIL_PIXELS, PICKED_THUMBNAIL_PIXELS)
        return runCatching { context.contentResolver.loadThumbnail(source, size, null) }.getOrNull()
    }

    private fun firstFrame(source: Uri): Bitmap? {
        var frame: Bitmap? = null
        info {
            setDataSource(context, source)
            frame = frameAtTime?.let(::thumbnail)
        }
        return frame
    }

    private fun smallPhoto(source: Uri): Bitmap? {
        val copy = newFile("photo")
        try {
            val input = context.contentResolver.openInputStream(source) ?: return null
            input.use { from -> copy.outputStream().use { from.copyTo(it) } }
            return ProfilePhotoProcessor.decodeUpright(copy) { width, height ->
                ImageSizing.fittingScale(width, height, PICKED_THUMBNAIL_PIXELS)
            }
        } finally {
            copy.delete()
        }
    }

    /** Our own recording, not converted. Null when it isn't fit to send like that. */
    suspend fun recordedClip(file: File): PreparedMedia? = withContext(Dispatchers.IO) {
        try {
            if (clipFormat(file).canSendAsIs) describe(file) else null
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            // Converting it may still work, and otherwise says what is wrong.
            null
        }
    }

    private fun clipFormat(file: File): ClipFormat {
        val extractor = MediaExtractor()
        val trackTypes = try {
            extractor.setDataSource(file.path)
            (0 until extractor.trackCount).map {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME).orEmpty()
            }
        } finally {
            extractor.release()
        }
        var hasLocation = false
        info {
            setDataSource(file.path)
            hasLocation = extractMetadata(MediaMetadataRetriever.METADATA_KEY_LOCATION) != null
        }
        return ClipFormat(trackTypes, file.length(), hasLocation)
    }

    /** H.264 MP4 in the first of [qualities] that is under the limit: up to 720p, or else 540p. */
    suspend fun video(source: Uri, qualities: List<VideoQuality> = VideoQuality.STEPS): PreparedMedia {
        val original = withContext(Dispatchers.IO) { info { setDataSource(context, source) } }
        var problem = MediaException.tooLarge(MediaKind.VIDEO)
        qualities.forEach { quality ->
            val output = withContext(Dispatchers.IO) { newFile("mp4") }
            var keep = false
            try {
                if (export(source, original, quality, output)) {
                    val prepared = withContext(Dispatchers.IO) { describe(output) }
                    keep = true
                    return prepared
                }
                problem = MediaException.tooLarge(MediaKind.VIDEO)
            } catch (error: MediaException) {
                // Some phones can convert to the smaller size only.
                problem = error
            } finally {
                if (!keep) output.delete()
            }
        }
        throw problem
    }

    /** False when the result is over the limit; it stops as soon as that is known. */
    @OptIn(UnstableApi::class)
    private suspend fun export(source: Uri, original: VideoInfo, quality: VideoQuality, output: File): Boolean =
        withContext(Dispatchers.Main) {
            val scaling = quality.scaledSize(original.width, original.height)?.let {
                Presentation.createForWidthAndHeight(it.width, it.height, Presentation.LAYOUT_SCALE_TO_FIT)
            }
            val item = EditedMediaItem.Builder(MediaItem.fromUri(source))
                .setEffects(Effects(emptyList(), listOfNotNull<Effect>(scaling)))
                .build()
            // Everyone's phone can show SDR. Asking for it also means a video is always converted.
            val composition = Composition.Builder(EditedMediaItemSequence.Builder(item).build())
                .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
                .build()
            val encoders = DefaultEncoderFactory.Builder(context)
                .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(quality.bitrate).build())
                .build()
            val transformer = Transformer.Builder(context)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(encoders)
                .setMuxerFactory(PlainMuxerFactory())
                .build()

            var tooLarge = false
            coroutineScope {
                val conversion = launch { transformer.run(composition, output) }
                val sizeCheck = launch {
                    while (true) {
                        delay(SIZE_CHECK_MS)
                        if (output.length() >= MediaLimits.VIDEO_MAX_BYTES) {
                            tooLarge = true
                            conversion.cancel()
                        }
                    }
                }
                conversion.join()
                sizeCheck.cancel()
            }
            !tooLarge && output.length() < MediaLimits.VIDEO_MAX_BYTES
        }

    /** On the main thread, which Transformer needs. */
    @OptIn(UnstableApi::class)
    private suspend fun Transformer.run(composition: Composition, output: File) =
        suspendCancellableCoroutine { continuation ->
            addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    if (continuation.isActive) continuation.resume(Unit)
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    if (continuation.isActive) {
                        continuation.resumeWithException(MediaException.videoExportFailed(exportException))
                    }
                }
            })
            continuation.invokeOnCancellation { cancel() }
            start(composition, output.path)
        }

    private fun describe(output: File): PreparedMedia {
        val size = output.length()
        MediaLimits.validate(size, MediaKind.VIDEO)
        var poster: Bitmap? = null
        val info = info {
            setDataSource(output.path)
            // Should never happen; better not to send it than to give away a place.
            if (extractMetadata(MediaMetadataRetriever.METADATA_KEY_LOCATION) != null) {
                throw MediaException.videoExportFailed()
            }
            val durationMs = extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
            poster = getFrameAtTime(min(500, durationMs / 2) * 1000, MediaMetadataRetriever.OPTION_CLOSEST)
                ?.let(::thumbnail)
        }
        return PreparedMedia(
            content = PreparedMedia.Content.TempFile(output),
            sizeBytes = size,
            width = info.width,
            height = info.height,
            durationSeconds = info.durationSeconds,
            thumbnail = poster?.let { jpeg(it, THUMBNAIL_QUALITY) },
            preview = poster?.asImageBitmap(),
        )
    }

    /** Size as shown, so already turned upright. */
    private class VideoInfo(val width: Int, val height: Int, val durationSeconds: Double)

    private fun info(read: MediaMetadataRetriever.() -> Unit): VideoInfo {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.read()
            fun number(key: Int) = retriever.extractMetadata(key)?.toLongOrNull() ?: 0
            val width = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH).toInt()
            val height = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT).toInt()
            if (width <= 0 || height <= 0) throw MediaException.unreadable()
            val isTurned = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) % 180 != 0L
            val seconds = number(MediaMetadataRetriever.METADATA_KEY_DURATION) / 1000.0
            return if (isTurned) VideoInfo(height, width, seconds) else VideoInfo(width, height, seconds)
        } catch (error: CancellationException) {
            throw error
        } catch (error: MediaException) {
            throw error
        } catch (error: Exception) {
            // It throws plain RuntimeExceptions for files it can't read.
            throw MediaException.unreadable(error)
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun newFile(extension: String): File {
        folder.mkdirs()
        return File.createTempFile("send", ".$extension", folder)
    }

    /** JPEG has no transparency; without this, transparent parts turn black. */
    private fun opaque(photo: Bitmap): Bitmap {
        val result = Bitmap.createBitmap(photo.width, photo.height, Bitmap.Config.ARGB_8888)
        Canvas(result).apply {
            drawColor(Color.WHITE)
            drawBitmap(photo, 0f, 0f, null)
        }
        return result
    }

    private fun thumbnail(photo: Bitmap): Bitmap {
        val scale = ImageSizing.fittingScale(photo.width, photo.height, MediaLimits.THUMBNAIL_MAX_PIXELS)
        val width = max(1, (photo.width * scale).roundToInt())
        val height = max(1, (photo.height * scale).roundToInt())
        var image = photo
        // In halves: scaling far down in one step looks jagged.
        while (image.width >= width * 2 && image.height >= height * 2) {
            image = Bitmap.createScaledBitmap(image, image.width / 2, image.height / 2, true)
        }
        return Bitmap.createScaledBitmap(image, width, height, true)
    }

    private fun jpeg(image: Bitmap, quality: Int): ByteArray {
        val output = ByteArrayOutputStream()
        if (!image.compress(Bitmap.CompressFormat.JPEG, quality, output)) throw MediaException.unreadable()
        return output.toByteArray()
    }

    private companion object {
        val PHOTO_QUALITIES = listOf(80, 65, 50, 35)
        const val THUMBNAIL_QUALITY = 80
        const val SIZE_CHECK_MS = 500L
        const val PICKED_THUMBNAIL_PIXELS = 320
    }
}

/** Writes only picture and sound. Transformer would otherwise copy the video's location. */
@OptIn(UnstableApi::class)
private class PlainMuxerFactory(private val muxers: Muxer.Factory = DefaultMuxer.Factory()) : Muxer.Factory by muxers {
    override fun create(path: String): Muxer = PlainMuxer(muxers.create(path))

    override fun supportsWritingNegativeTimestampsInEditList() = muxers.supportsWritingNegativeTimestampsInEditList()
}

@OptIn(UnstableApi::class)
private class PlainMuxer(muxer: Muxer) : Muxer by muxer {
    override fun addMetadataEntry(metadataEntry: Metadata.Entry) = Unit
}
