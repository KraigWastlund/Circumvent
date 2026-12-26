package com.ktw.circumvent.util

import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A photo or video that can be shown in the chat and opened full screen. */
sealed interface MediaViewerTarget {
    val path: String

    /** The picture to show in the chat; null for a video without a thumbnail. */
    val previewPath: String?

    data class Photo(override val path: String, val thumbnailPath: String?) : MediaViewerTarget {
        override val previewPath: String get() = thumbnailPath ?: path
    }

    data class Video(override val path: String, override val previewPath: String?) : MediaViewerTarget

    companion object {
        fun of(message: Message): MediaViewerTarget? {
            val path = message.mediaPath?.takeIf { it.isNotEmpty() } ?: return null
            val thumbnail = message.thumbnailPath?.takeIf { it.isNotEmpty() }
            return when (message.type) {
                MessageType.IMAGE -> Photo(path, thumbnail)
                MessageType.VIDEO -> Video(path, thumbnail)
                else -> null
            }
        }
    }
}

/** One page of the full-screen viewer. */
data class ViewerItem(val messageId: String, val target: MediaViewerTarget)

/** Swiping through a chat's photos and videos in the full-screen viewer. */
object MediaViewerPages {
    /** Closer to the oldest loaded one than this, the messages before it are loaded. */
    private const val LOAD_OLDER_WITHIN = 2

    /** A chat can go on for years without a photo, so the search for the next one stops at some point. */
    private const val MAX_PAGES_WITHOUT_MEDIA = 3

    /** Everything the viewer can show, in the order of [messages]. */
    fun of(messages: List<Message>): List<ViewerItem> = messages
        .filterNot { it.isDeleted }
        .mapNotNull { message -> MediaViewerTarget.of(message)?.let { ViewerItem(message.id, it) } }
        .distinctBy { it.messageId }

    /** @param pagesSearched Pages of older messages loaded since the last one with a photo or video. */
    fun shouldLoadOlder(index: Int, pagesSearched: Int): Boolean =
        index in 0 until LOAD_OLDER_WITHIN && pagesSearched < MAX_PAGES_WITHOUT_MEDIA

    fun positionLabel(index: Int, count: Int): String = "${index + 1} of $count"
}

/** What can be sent. [type] is the message's type. */
enum class MediaKind(val type: MessageType, val noun: String, val fileExtension: String, val contentType: String) {
    IMAGE(MessageType.IMAGE, "photo", "jpg", "image/jpeg"),
    VIDEO(MessageType.VIDEO, "video", "mp4", "video/mp4"),
    AUDIO(MessageType.AUDIO, "voice message", "m4a", "audio/mp4"),
    ;

    /** For the chat list, the same as `MessageHelpers.previewText`. */
    val previewText: String
        get() = when (this) {
            IMAGE -> "Photo"
            VIDEO -> "Video"
            AUDIO -> "Voice message"
        }
}

/** A photo or video from the full-screen viewer, as a file outside Yak Yak. */
data class ExportedMedia(val kind: MediaKind, val fileExtension: String, val contentType: String) {
    /** The app it is shared with may show this name. */
    val shareName: String get() = "Yak Yak ${kind.previewText}.$fileExtension"

    /** Has the time in it because Android gives up after about 30 files with the same name. */
    fun galleryName(epochMs: Long, zone: ZoneId = ZoneId.systemDefault()): String {
        val time = DateTimeFormatter.ofPattern("yyyyMMdd_HHmmss_SSS", Locale.ROOT)
            .format(Instant.ofEpochMilli(epochMs).atZone(zone))
        return "Yak Yak $time.$fileExtension"
    }

    companion object {
        fun of(target: MediaViewerTarget): ExportedMedia = when {
            target is MediaViewerTarget.Video -> of(MediaKind.VIDEO)
            // Sent from an iPhone's GIF keyboard.
            target.path.endsWith(".gif") -> ExportedMedia(MediaKind.IMAGE, "gif", "image/gif")
            else -> of(MediaKind.IMAGE)
        }

        private fun of(kind: MediaKind) = ExportedMedia(kind, kind.fileExtension, kind.contentType)
    }
}

/** Why a photo or video can't be sent, in words for the user. */
class MediaException(
    message: String,
    /** False when trying again can't help. */
    val canRetry: Boolean = true,
    cause: Throwable? = null,
) : Exception(message, cause) {
    companion object {
        fun tooLarge(kind: MediaKind) = MediaException(
            when (kind) {
                MediaKind.IMAGE -> "This photo is too large to send (max 15 MB)."
                MediaKind.VIDEO -> "This video is too large to send (max 50 MB). Try a shorter clip."
                MediaKind.AUDIO -> "This voice message is too large to send (max 10 MB)."
            },
            canRetry = false,
        )

        fun empty() = MediaException("That file is empty.", canRetry = false)

        fun unreadable(cause: Throwable? = null) =
            MediaException("Couldn't read that photo or video.", cause = cause)

        fun videoExportFailed(cause: Throwable? = null) =
            MediaException("Couldn't prepare that video for sending.", cause = cause)
    }
}

/** `firebase/storage.rules` keeps files under these sizes. */
object MediaLimits {
    const val IMAGE_MAX_BYTES = 15L * 1024 * 1024
    const val VIDEO_MAX_BYTES = 50L * 1024 * 1024

    /** Longest edge of a sent photo. */
    const val IMAGE_MAX_PIXELS = 2048

    /** Longest edge of a thumbnail. */
    const val THUMBNAIL_MAX_PIXELS = 480

    /** How many can be picked at once. */
    const val MAX_PICKED = 10

    /** The longest video to take in a chat. One this long is under the limit after converting. */
    const val MAX_RECORDING_SECONDS = 60

    /** The longest video from the video button in the composer. */
    const val MAX_CLIP_SECONDS = 5

    /** At 480p a clip of the maximum length is about 700 KB. A bigger one is converted before it is sent. */
    const val CLIP_MAX_BYTES = 1024L * 1024

    /** Shorter ones are accidental, as with voice messages. */
    const val MIN_CLIP_SECONDS = VoiceLimits.MIN_SECONDS

    fun maxBytes(kind: MediaKind): Long = when (kind) {
        MediaKind.IMAGE -> IMAGE_MAX_BYTES
        MediaKind.VIDEO -> VIDEO_MAX_BYTES
        MediaKind.AUDIO -> VoiceLimits.MAX_BYTES
    }

    fun validate(sizeBytes: Long, kind: MediaKind) {
        if (sizeBytes <= 0) throw MediaException.empty()
        if (sizeBytes >= maxBytes(kind)) throw MediaException.tooLarge(kind)
    }
}

/** Where files are in Storage. The object id is the message id, so a message and its files share it. */
object MediaPaths {
    fun main(chatId: String, senderId: String, objectId: String, kind: MediaKind): String =
        "chats/$chatId/media/$senderId/$objectId.${kind.fileExtension}"

    fun thumbnail(chatId: String, senderId: String, objectId: String): String =
        "chats/$chatId/media/$senderId/${objectId}_thumb.jpg"
}

object UploadProgress {
    /** The thumbnail counts for 10%, the photo or video for the rest. */
    fun combined(thumbnail: Double, main: Double): Double =
        thumbnail.coerceIn(0.0, 1.0) * 0.1 + main.coerceIn(0.0, 1.0) * 0.9
}

/** A photo, video or voice message whose files are uploaded. */
data class MediaMessageDraft(
    val chatId: String,
    val senderId: String,
    val objectId: String,
    val kind: MediaKind,
    val width: Int?,
    val height: Int?,
    val durationSeconds: Double?,
    val sizeBytes: Long,
    val hasThumbnail: Boolean,
    /** Voice messages only. */
    val waveform: String? = null,
) {
    val mediaPath: String get() = MediaPaths.main(chatId, senderId, objectId, kind)
    val thumbnailPath: String? get() = if (hasThumbnail) MediaPaths.thumbnail(chatId, senderId, objectId) else null

    /** The message's fields, except `createdAt`. `isValidMediaMetadata` in firestore.rules checks them. */
    fun messageFields(): Map<String, Any> = buildMap {
        put("senderId", senderId)
        put("type", kind.type.wireValue)
        put("mediaPath", mediaPath)
        put("contentType", kind.contentType)
        put("sizeBytes", sizeBytes)
        thumbnailPath?.let { put("thumbnailPath", it) }
        width?.takeIf { it in 1..20_000 }?.let { put("width", it) }
        height?.takeIf { it in 1..20_000 }?.let { put("height", it) }
        durationSeconds
            ?.takeIf { kind != MediaKind.IMAGE && it.isFinite() && it >= 0 }
            ?.let { put("durationSeconds", min(it, 3600.0)) }
        waveform?.takeIf { kind == MediaKind.AUDIO && it.isNotEmpty() }?.let { put("waveform", it) }
    }
}

/** One try at converting a video. The next one is smaller, for when the result is over the limit. */
data class VideoQuality(val longSide: Int, val shortSide: Int, val bitrate: Int) {
    /** Size to scale an upright video to, or null when it already fits. Encoders need even numbers. */
    fun scaledSize(width: Int, height: Int): ImageSizing.Size? {
        val scale = min(longSide.toDouble() / max(width, height), shortSide.toDouble() / min(width, height))
        if (scale >= 1) return null
        fun even(side: Int) = max(2, (side * scale / 2).roundToInt() * 2)
        return ImageSizing.Size(even(width), even(height))
    }

    companion object {
        val STEPS = listOf(VideoQuality(1280, 720, 5_000_000), VideoQuality(960, 540, 2_500_000))

        /** For videos from the composer's video button: 480p, small enough to arrive quickly. */
        val CLIP = VideoQuality(854, 480, 1_000_000)
    }
}

/** What the file of a video from the composer's video button turned out to be. */
data class ClipFormat(val trackTypes: List<String>, val sizeBytes: Long, val hasLocation: Boolean) {
    /** The camera already made it small, in a format every phone plays. Converting it again only takes time. */
    val canSendAsIs: Boolean
        get() = trackTypes.count { it == H264 } == 1 &&
            trackTypes.all { it == H264 || it == AAC } &&
            sizeBytes in 1..MediaLimits.CLIP_MAX_BYTES &&
            !hasLocation

    private companion object {
        const val H264 = "video/avc"
        const val AAC = "audio/mp4a-latm"
    }
}

object ImageSizing {
    data class Size(val width: Int, val height: Int)

    private const val MAX_WIDTH = 240
    private const val MAX_HEIGHT = 320

    /** Keeps very long, thin pictures big enough to see and tap. */
    private const val MIN_SIDE = 48

    /** Size in dp of a photo or video in the chat; a square when its shape isn't known. */
    fun bubbleSize(width: Int?, height: Int?): Size {
        if (width == null || height == null || width <= 0 || height <= 0) return Size(MAX_WIDTH, MAX_WIDTH)
        val scale = min(MAX_WIDTH.toDouble() / width, MAX_HEIGHT.toDouble() / height)
        return Size(
            (width * scale).roundToInt().coerceIn(MIN_SIDE, MAX_WIDTH),
            (height * scale).roundToInt().coerceIn(MIN_SIDE, MAX_HEIGHT),
        )
    }

    /** Factor that brings the longest edge down to [maxPixels]; never enlarges. */
    fun fittingScale(width: Int, height: Int, maxPixels: Int): Float =
        min(1f, maxPixels.toFloat() / max(1, max(width, height)))

    /** How much to shrink while decoding (a power of two) without going below [wanted] on the longest edge. */
    fun sampleSize(width: Int, height: Int, wanted: Int): Int {
        var sample = 1
        while (max(width, height) / (sample * 2) >= wanted) sample *= 2
        return sample
    }
}

object MediaDuration {
    fun label(seconds: Double): String {
        val total = max(0, seconds.toInt())
        return String.format(Locale.ROOT, "%d:%02d", total / 60, total % 60)
    }
}
