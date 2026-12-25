package com.ktw.circumvent

import com.ktw.circumvent.data.MediaOutbox
import com.ktw.circumvent.data.MediaSendSteps
import com.ktw.circumvent.data.PreparedMedia
import com.ktw.circumvent.data.VoiceRecording
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.ClipFormat
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.ImageSizing
import com.ktw.circumvent.util.MediaException
import com.ktw.circumvent.util.MediaKind
import com.ktw.circumvent.util.MediaLimits
import com.ktw.circumvent.util.MediaMessageDraft
import com.ktw.circumvent.util.PendingMedia
import com.ktw.circumvent.util.PendingMedia.Phase
import com.ktw.circumvent.util.PendingText
import com.ktw.circumvent.util.UploadProgress
import com.ktw.circumvent.util.VideoQuality
import com.ktw.circumvent.util.waitingIn
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

@OptIn(ExperimentalCoroutinesApi::class)
class MediaSendingTest {
    private class FakeSteps : MediaSendSteps {
        var nextId = 1
        val prepared = mutableListOf<String>()
        val sent = mutableListOf<MediaMessageDraft>()
        val closed = mutableListOf<String>()
        var prepareError: Exception? = null
        var uploadError: Exception? = null

        /** False for a clip that the camera made too big, or in another format. */
        var clipIsFine = true
        val converted = mutableListOf<String>()
        var preparing = CompletableDeferred(Unit)
        var uploading = CompletableDeferred(Unit)
        var sending = CompletableDeferred(Unit)
        var report: (Double, Double) -> Unit = { _, _ -> }

        override fun newMessageId(chatId: String) = "m${nextId++}"
        override fun open(source: String) = if (source.startsWith("video")) MediaKind.VIDEO else MediaKind.IMAGE

        override suspend fun prepare(source: String, kind: MediaKind): PreparedMedia {
            prepared += source
            preparing.await()
            prepareError?.let { throw it }
            return media()
        }

        override suspend fun recordedClip(source: String) = if (clipIsFine) media() else null

        override suspend fun convertClip(source: String): PreparedMedia {
            converted += source
            return media()
        }

        private fun media() =
            PreparedMedia(PreparedMedia.Content.Bytes(ByteArray(3)), 3, 30, 40, null, ByteArray(1), null)

        override suspend fun upload(
            media: PreparedMedia,
            draft: MediaMessageDraft,
            onProgress: (Double, Double) -> Unit,
        ) {
            report = onProgress
            uploading.await()
            uploadError?.let { throw it }
        }

        override suspend fun send(draft: MediaMessageDraft) {
            sending.await()
            sent += draft
        }

        val texts = mutableListOf<Pair<String, String>>()
        var textError: Exception? = null
        override suspend fun sendText(item: PendingMedia, text: PendingText) {
            textError?.let { throw it }
            texts += item.id to text.text.text
        }

        override fun close(source: String, prepared: PreparedMedia?) {
            closed += source
        }
    }

    private val steps = FakeSteps()
    private fun TestScope.outbox() = MediaOutbox(steps, backgroundScope)
    private fun MediaOutbox.phases() = items.value.map { it.phase }

    @Test
    fun sendsAndShowsEachStep() = runTest {
        steps.preparing = CompletableDeferred()
        steps.uploading = CompletableDeferred()
        steps.sending = CompletableDeferred()
        val outbox = outbox()
        outbox.send("photo", "c1", "alice")
        runCurrent()
        assertEquals("Preparing photo…", outbox.items.value.single().statusText)

        steps.preparing.complete(Unit)
        runCurrent()
        steps.report(1.0, 0.5)
        assertEquals("Uploading 55%", outbox.items.value.single().statusText)
        assertEquals(30, outbox.items.value.single().width)

        steps.uploading.complete(Unit)
        runCurrent()
        steps.report(1.0, 1.0)
        assertEquals("Sending…", outbox.items.value.single().statusText)

        steps.sending.complete(Unit)
        runCurrent()
        assertTrue(outbox.items.value.isEmpty())
        assertEquals("m1", steps.sent.single().objectId)
        assertEquals(listOf("photo"), steps.closed)
    }

    @Test
    fun preparesOneAtATime() = runTest {
        steps.preparing = CompletableDeferred()
        val outbox = outbox()
        outbox.send("a", "c1", "alice")
        outbox.send("b", "c1", "alice")
        runCurrent()
        assertEquals(listOf("a"), steps.prepared)
        steps.preparing.complete(Unit)
        runCurrent()
        assertEquals(listOf("m1", "m2"), steps.sent.map { it.objectId })
    }

    @Test
    fun retryUploadsAgainWithoutPreparingAgain() = runTest {
        steps.uploadError = MediaException("Upload failed.")
        val outbox = outbox()
        outbox.send("photo", "c1", "alice")
        runCurrent()
        assertEquals(listOf(Phase.Failed("Upload failed.", canRetry = true)), outbox.phases())
        assertTrue(steps.closed.isEmpty())

        steps.uploadError = null
        outbox.retry("m1")
        runCurrent()
        assertTrue(outbox.items.value.isEmpty())
        assertEquals(listOf("photo"), steps.prepared)
        assertEquals("m1", steps.sent.single().objectId)
    }

    @Test
    fun tooLargeCanOnlyBeDiscarded() = runTest {
        steps.prepareError = MediaException.tooLarge(MediaKind.VIDEO)
        val outbox = outbox()
        outbox.send("video", "c1", "alice")
        runCurrent()
        val failed = outbox.phases().single() as Phase.Failed
        assertEquals("This video is too large to send (max 50 MB). Try a shorter clip.", failed.message)
        assertFalse(failed.canRetry)
        outbox.retry("m1")
        runCurrent()
        assertEquals(listOf("video"), steps.prepared)

        outbox.discard("m1")
        assertTrue(outbox.items.value.isEmpty())
        assertEquals(listOf("video"), steps.closed)
    }

    @Test
    fun voiceMessagesSendWithoutPreparingAndCanBeRetried() = runTest {
        steps.uploadError = MediaException("Upload failed.")
        val outbox = outbox()
        outbox.sendVoice(VoiceRecording(File("v.m4a"), 2_000, 4.5, "0f8"), "c1", "alice")
        assertEquals("0f8", outbox.items.value.single().waveform)
        runCurrent()
        assertEquals(listOf(Phase.Failed("Upload failed.", canRetry = true)), outbox.phases())
        assertTrue(steps.closed.isEmpty())

        steps.uploadError = null
        outbox.retry("m1")
        runCurrent()
        assertTrue(steps.prepared.isEmpty())
        assertEquals(listOf("v.m4a"), steps.closed)
        // `isValidMediaMetadata` in firestore.rules allows exactly these.
        assertEquals(
            mapOf(
                "senderId" to "alice",
                "type" to "audio",
                "mediaPath" to "chats/c1/media/alice/m1.m4a",
                "contentType" to "audio/mp4",
                "sizeBytes" to 2_000L,
                "durationSeconds" to 4.5,
                "waveform" to "0f8",
            ),
            steps.sent.single().messageFields(),
        )
    }

    @Test
    fun signingOutDropsSends() = runTest {
        steps.uploading = CompletableDeferred()
        val outbox = outbox()
        outbox.send("photo", "c1", "alice")
        runCurrent()
        outbox.keepOnly("alice")
        assertEquals(1, outbox.items.value.size)
        outbox.keepOnly(null)
        steps.uploading.complete(Unit)
        runCurrent()
        assertTrue(outbox.items.value.isEmpty())
        assertTrue(steps.sent.isEmpty())
    }

    @Test
    fun pendingRowIsHiddenOnceItsMessageIsInTheChat() {
        val pending = listOf(
            PendingMedia("m1", "c1", "alice", MediaKind.IMAGE),
            PendingMedia("m2", "c1", "alice", MediaKind.IMAGE),
            PendingMedia("m3", "c2", "alice", MediaKind.IMAGE),
        )
        val message = Message("m1", "c1", "alice", MessageType.IMAGE, createdAtEpochMs = 1)
        assertEquals(listOf("m2"), pending.waitingIn("c1", listOf(message)).map { it.id })
    }

    @Test
    fun messageFieldsMatchTheRules() {
        val video = MediaMessageDraft("c1", "alice", "m1", MediaKind.VIDEO, 720, 1280, 12.5, 4_000, hasThumbnail = true)
        assertEquals(
            mapOf(
                "senderId" to "alice",
                "type" to "video",
                "mediaPath" to "chats/c1/media/alice/m1.mp4",
                "contentType" to "video/mp4",
                "sizeBytes" to 4_000L,
                "thumbnailPath" to "chats/c1/media/alice/m1_thumb.jpg",
                "width" to 720,
                "height" to 1280,
                "durationSeconds" to 12.5,
            ),
            video.messageFields(),
        )
        val photo = video.copy(kind = MediaKind.IMAGE, width = 0, hasThumbnail = false).messageFields()
        assertEquals("chats/c1/media/alice/m1.jpg", photo["mediaPath"])
        assertEquals(setOf("senderId", "type", "mediaPath", "contentType", "sizeBytes", "height"), photo.keys)
    }

    @Test
    fun sizeLimits() {
        MediaLimits.validate(MediaLimits.IMAGE_MAX_BYTES - 1, MediaKind.IMAGE)
        assertEquals(
            "This photo is too large to send (max 15 MB).",
            assertThrows(MediaException::class.java) {
                MediaLimits.validate(MediaLimits.IMAGE_MAX_BYTES, MediaKind.IMAGE)
            }.message,
        )
        assertThrows(MediaException::class.java) { MediaLimits.validate(0, MediaKind.VIDEO) }
        assertEquals(0.5f, ImageSizing.fittingScale(4096, 3000, 2048), 0f)
        assertEquals(1f, ImageSizing.fittingScale(100, 200, 2048), 0f)
        assertEquals(0.1, UploadProgress.combined(1.0, 0.0), 1e-9)
    }

    @Test
    fun videosFitTheirQualityEitherWayUp() {
        val hd = VideoQuality.STEPS.first()
        assertEquals(ImageSizing.Size(1280, 720), hd.scaledSize(3840, 2160))
        assertEquals(ImageSizing.Size(720, 1280), hd.scaledSize(1080, 1920))
        assertEquals(ImageSizing.Size(960, 720), hd.scaledSize(1440, 1080))
        assertNull(hd.scaledSize(1280, 720))
        assertNull(hd.scaledSize(640, 480))
        assertEquals(ImageSizing.Size(960, 540), VideoQuality.STEPS.last().scaledSize(1280, 720))
    }

    @Test
    fun clipsAreSentUnchangedWithoutWaitingForAnotherVideo() = runTest {
        val steps = FakeSteps().apply { preparing = CompletableDeferred() }
        val outbox = MediaOutbox(steps, this)
        outbox.send("video-long", "c1", "alice")
        outbox.sendClip("video-clip", "c1", "alice")
        runCurrent()
        assertEquals(listOf("m2"), steps.sent.map { it.objectId })
        assertEquals(MediaKind.VIDEO, steps.sent.single().kind)
        assertEquals(listOf("video-long"), steps.prepared)
        assertEquals(emptyList<String>(), steps.converted)
        assertEquals(listOf("video-clip"), steps.closed)
        steps.preparing.complete(Unit)
        runCurrent()
        assertEquals(listOf("m2", "m1"), steps.sent.map { it.objectId })
    }

    @Test
    fun clipsThatAreNotFineAreConvertedOnce() = runTest {
        val steps = FakeSteps().apply {
            clipIsFine = false
            uploadError = MediaException("Upload failed.")
        }
        val outbox = MediaOutbox(steps, this)
        outbox.sendClip("video-clip", "c1", "alice")
        runCurrent()
        steps.uploadError = null
        outbox.retry("m1")
        runCurrent()
        assertEquals(listOf("m1"), steps.sent.map { it.objectId })
        assertEquals(listOf("video-clip"), steps.converted)
        assertEquals(emptyList<String>(), steps.prepared)
    }

    @Test
    fun onlySmallH264ClipsAreSentAsTheyAre() {
        val clip = ClipFormat(listOf("video/avc", "audio/mp4a-latm"), 700_000, hasLocation = false)
        assertTrue(clip.canSendAsIs)
        // Without the microphone.
        assertTrue(clip.copy(trackTypes = listOf("video/avc")).canSendAsIs)
        assertFalse(clip.copy(trackTypes = listOf("video/hevc", "audio/mp4a-latm")).canSendAsIs)
        assertFalse(clip.copy(trackTypes = listOf("video/avc", "audio/3gpp")).canSendAsIs)
        assertFalse(clip.copy(trackTypes = listOf("audio/mp4a-latm")).canSendAsIs)
        assertFalse(clip.copy(sizeBytes = MediaLimits.CLIP_MAX_BYTES + 1).canSendAsIs)
        assertFalse(clip.copy(sizeBytes = 0).canSendAsIs)
        assertFalse(clip.copy(hasLocation = true).canSendAsIs)
    }

    @Test
    fun clipsAre480pAndOtherVideosKeepTheirQuality() {
        assertEquals(ImageSizing.Size(480, 854), VideoQuality.CLIP.scaledSize(720, 1280))
        assertNull(VideoQuality.CLIP.scaledSize(480, 720))
        assertTrue(VideoQuality.CLIP.bitrate in 900_000..1_200_000)
        assertEquals(
            listOf(VideoQuality(1280, 720, 5_000_000), VideoQuality(960, 540, 2_500_000)),
            VideoQuality.STEPS,
        )
    }

    private val hello = PendingText(FormattedText.plain("Hello"))

    @Test
    fun pickedPhotosWaitForSend() = runTest {
        val outbox = outbox()
        assertTrue(outbox.stage(listOf("photo1", "video1", "photo1"), "chat", "me"))
        assertTrue(outbox.stage(listOf("photo1"), "chat", "me"))
        outbox.stage(listOf("photo2"), "other", "me")
        runCurrent()
        assertEquals(listOf("photo1", "video1", "photo2"), outbox.staged.value.map { it.source })
        assertTrue(outbox.items.value.isEmpty())

        outbox.unstage(outbox.staged.value.first())
        assertEquals(listOf("photo1"), steps.closed)

        outbox.sendStaged("chat", "me", text = null)
        runCurrent()
        assertEquals(listOf(MediaKind.VIDEO), steps.sent.map { it.kind })
        assertTrue(steps.texts.isEmpty())
        assertEquals(listOf("photo2"), outbox.staged.value.map { it.source })
    }

    @Test
    fun onlySoManyCanBePicked() = runTest {
        val outbox = outbox()
        assertTrue(outbox.stage(List(8) { "photo$it" }, "chat", "me"))
        assertFalse(outbox.stage(List(5) { "more$it" }, "chat", "me"))
        assertEquals(MediaLimits.MAX_PICKED, outbox.staged.value.size)
    }

    @Test
    fun textGoesOutAfterAllItsPhotos() = runTest {
        val outbox = outbox()
        steps.sending = CompletableDeferred()
        outbox.stage(listOf("photo1", "photo2"), "chat", "me")
        outbox.sendStaged("chat", "me", hello)
        runCurrent()
        assertEquals(listOf(Phase.Sending, Phase.Sending, Phase.Waiting), outbox.phases())
        assertTrue(steps.texts.isEmpty())

        steps.sending.complete(Unit)
        runCurrent()
        assertEquals(2, steps.sent.size)
        assertEquals(listOf("m3" to "Hello"), steps.texts)
        assertTrue(outbox.items.value.isEmpty())
    }

    @Test
    fun textWaitsForAFailedPhoto() = runTest {
        val outbox = outbox()
        steps.uploadError = MediaException("No connection")
        outbox.stage(listOf("photo1"), "chat", "me")
        outbox.sendStaged("chat", "me", hello)
        runCurrent()
        assertEquals(Phase.Waiting, outbox.phases().last())

        steps.uploadError = null
        outbox.retry("m1")
        runCurrent()
        assertEquals(listOf("m2" to "Hello"), steps.texts)
    }

    @Test
    fun textStaysWhenItsOnlyPhotoIsDiscarded() = runTest {
        val outbox = outbox()
        steps.uploadError = MediaException("No connection")
        outbox.stage(listOf("photo1"), "chat", "me")
        outbox.sendStaged("chat", "me", hello)
        runCurrent()
        outbox.discard("m1")
        runCurrent()
        assertTrue(steps.texts.isEmpty())
        assertTrue((outbox.phases().single() as Phase.Failed).canRetry)

        steps.textError = MediaException("No connection")
        outbox.retry("m2")
        runCurrent()
        assertTrue(outbox.phases().single() is Phase.Failed)

        steps.textError = null
        outbox.retry("m2")
        runCurrent()
        assertEquals(listOf("m2" to "Hello"), steps.texts)
        assertTrue(outbox.items.value.isEmpty())
    }

    @Test
    fun signingOutDropsPickedPhotosAndWaitingText() = runTest {
        val outbox = outbox()
        steps.uploadError = MediaException("No connection")
        outbox.stage(listOf("photo1", "photo2"), "chat", "me")
        outbox.sendStaged("chat", "me", hello)
        runCurrent()
        // One is sent, so once the other is gone the text would go out.
        steps.uploadError = null
        outbox.retry("m1")
        runCurrent()
        assertEquals(1, steps.sent.size)
        assertEquals(Phase.Waiting, outbox.phases().last())
        outbox.stage(listOf("photo3"), "chat", "me")
        outbox.keepOnly(null)
        runCurrent()
        assertTrue(steps.texts.isEmpty())
        assertTrue(outbox.items.value.isEmpty())
        assertTrue(outbox.staged.value.isEmpty())
    }
}
