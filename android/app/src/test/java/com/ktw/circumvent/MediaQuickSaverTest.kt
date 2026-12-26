package com.ktw.circumvent

import com.ktw.circumvent.ui.MediaQuickSaver
import com.ktw.circumvent.ui.MediaQuickSaver.Phase
import com.ktw.circumvent.util.ExportedMedia
import com.ktw.circumvent.util.MediaViewerTarget
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class MediaQuickSaverTest {
    private val photo = MediaViewerTarget.Photo("a.jpg", "a_thumb.jpg")
    private val video = MediaViewerTarget.Video("b.mp4", null)
    private val messages = mutableListOf<String>()
    private val saved = mutableListOf<Pair<File, ExportedMedia>>()

    private fun TestScope.saver(
        fullSizeFile: suspend (String, ExportedMedia) -> File = { path, _ -> File(path) },
        addToGallery: suspend (File, ExportedMedia) -> Unit = { file, media -> saved += file to media },
    ) = MediaQuickSaver(fullSizeFile, addToGallery, { messages += it }, this)

    @Test
    fun showsSavingThenACheckmarkThenTheButtonAgain() = runTest {
        val saver = saver()
        saver.save(photo)
        assertEquals(mapOf(photo.path to Phase.SAVING), saver.phases.value)
        runCurrent()
        assertEquals(listOf(File(photo.path) to ExportedMedia.of(photo)), saved)
        assertEquals(mapOf(photo.path to Phase.SAVED), saver.phases.value)
        advanceTimeBy(MediaQuickSaver.SAVED_MS + 1)
        assertTrue(saver.phases.value.isEmpty())
        assertTrue(messages.isEmpty())
    }

    @Test
    fun tappingAgainDoesNotSaveTwice() = runTest {
        val saver = saver()
        saver.save(photo)
        saver.save(photo)
        runCurrent()
        saver.save(photo)
        runCurrent()
        assertEquals(1, saved.size)
        advanceTimeBy(MediaQuickSaver.SAVED_MS + 1)
        saver.save(photo)
        runCurrent()
        assertEquals(2, saved.size)
    }

    @Test
    fun messagesAreSavedIndependently() = runTest {
        val slow = CompletableDeferred<File>()
        val saver = saver(fullSizeFile = { path, _ -> if (path == video.path) slow.await() else File(path) })
        saver.save(video)
        saver.save(photo)
        runCurrent()
        assertEquals(mapOf(video.path to Phase.SAVING, photo.path to Phase.SAVED), saver.phases.value)
        slow.complete(File(video.path))
        runCurrent()
        assertEquals(Phase.SAVED, saver.phases.value[video.path])
    }

    @Test
    fun failuresSaySoAndBringTheButtonBack() = runTest {
        val offline = saver(fullSizeFile = { _, _ -> throw IOException() })
        offline.save(video)
        runCurrent()
        assertEquals(listOf("Couldn't download the video. Check your connection and try again."), messages)
        assertTrue(offline.phases.value.isEmpty())

        messages.clear()
        val full = saver(addToGallery = { _, _ -> throw IOException() })
        full.save(photo)
        runCurrent()
        assertEquals(listOf("Couldn't save the photo. Make sure your phone has free space."), messages)
        assertTrue(full.phases.value.isEmpty())
    }
}
