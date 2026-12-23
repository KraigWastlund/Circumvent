package com.ktw.circumvent

import com.ktw.circumvent.data.ExportFiles
import com.ktw.circumvent.ui.MediaExporter
import com.ktw.circumvent.util.ExportedMedia
import com.ktw.circumvent.util.MediaViewerTarget
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.time.ZoneOffset

@OptIn(ExperimentalCoroutinesApi::class)
class MediaExportTest {
    @get:Rule
    val temporary = TemporaryFolder()

    private val photo = MediaViewerTarget.Photo("chats/c/media/u/m.jpg", "chats/c/media/u/m_thumb.jpg")
    private val video = MediaViewerTarget.Video("chats/c/media/u/m.mp4", null)
    private val messages = mutableListOf<String>()
    private val saved = mutableListOf<File>()

    private fun TestScope.exporter(
        target: MediaViewerTarget = photo,
        fullSizeFile: suspend (String, ExportedMedia) -> File = { path, _ -> File(path) },
        addToGallery: suspend (File, ExportedMedia) -> Unit = { file, _ -> saved += file },
    ) = MediaExporter(target, fullSizeFile, addToGallery, { messages += it }, this)

    @Test
    fun filesKeepTheirType() {
        assertEquals("image/jpeg", ExportedMedia.of(photo).contentType)
        assertEquals("Yak Yak Photo.jpg", ExportedMedia.of(photo).shareName)
        assertEquals("video/mp4", ExportedMedia.of(video).contentType)
        assertEquals("Yak Yak Video.mp4", ExportedMedia.of(video).shareName)
        val gif = ExportedMedia.of(MediaViewerTarget.Photo("a.gif", "a_thumb.jpg"))
        assertEquals("image/gif", gif.contentType)
        assertEquals("Yak Yak Photo.gif", gif.shareName)
        assertEquals("Yak Yak 19700101_000001_234.jpg", ExportedMedia.of(photo).galleryName(1234, ZoneOffset.UTC))
    }

    @Test
    fun saveAddsTheFullSizeFileAndConfirms() = runTest {
        val exporter = exporter()
        exporter.save()
        assertEquals(MediaExporter.Activity.SAVING, exporter.activity.value)
        runCurrent()
        assertEquals(listOf(File(photo.path)), saved)
        assertEquals(listOf("Photo saved to your gallery."), messages)
        assertNull(exporter.activity.value)
    }

    @Test
    fun saveFinishesAfterTheViewerCloses() = runTest {
        val exporter = exporter()
        exporter.save()
        exporter.onViewerClosed()
        runCurrent()
        assertEquals(1, saved.size)
        assertEquals(1, messages.size)
    }

    @Test
    fun failuresSaySoAndCanBeRetried() = runTest {
        val offline = exporter(video, fullSizeFile = { _, _ -> throw IOException() })
        offline.save()
        runCurrent()
        offline.share()
        runCurrent()
        assertEquals(List(2) { "Couldn't download the video. Check your connection and try again." }, messages)
        assertNull(offline.fileToShare.value)
        assertNull(offline.activity.value)

        messages.clear()
        val full = exporter(addToGallery = { _, _ -> throw IOException() })
        full.save()
        runCurrent()
        assertEquals(listOf("Couldn't save the photo. Make sure your phone has free space."), messages)
        assertNull(full.activity.value)
    }

    @Test
    fun oneThingAtATime() = runTest {
        val exporter = exporter()
        exporter.save()
        exporter.save()
        exporter.share()
        runCurrent()
        assertEquals(1, saved.size)
        assertNull(exporter.fileToShare.value)
    }

    @Test
    fun shareOpensOnceAndNotAfterClosing() = runTest {
        val exporter = exporter()
        exporter.share()
        runCurrent()
        assertEquals(File(photo.path), exporter.fileToShare.value)
        exporter.onShareSheetOpened()
        assertNull(exporter.fileToShare.value)

        val downloaded = CompletableDeferred<File>()
        val slow = exporter(fullSizeFile = { _, _ -> downloaded.await() })
        slow.share()
        runCurrent()
        slow.onViewerClosed()
        downloaded.complete(File("a.jpg"))
        runCurrent()
        assertNull(slow.fileToShare.value)
        assertTrue(messages.isEmpty())
    }

    @Test
    fun downloadsOnceAndCleansUpLater() = runTest {
        var downloads = 0
        var time = System.currentTimeMillis()
        val files = ExportFiles(temporary.root, now = { time }) { path, file ->
            downloads++
            file.writeText(path)
        }
        val media = ExportedMedia.of(photo)
        val first = files.get("a.jpg", media)
        assertEquals(first, files.get("a.jpg", media))
        assertEquals(1, downloads)
        assertEquals("a.jpg", first.readText())

        val second = files.get("b.jpg", media)
        assertNotEquals(first, second)
        assertEquals("b.jpg", second.readText())

        time += ExportFiles.KEEP_MS + 60_000
        files.get("c.jpg", media)
        assertEquals(1, temporary.root.listFiles()?.size)
    }

    @Test
    fun aBrokenDownloadIsNotKept() = runTest {
        var isOnline = false
        val files = ExportFiles(temporary.root) { _, file ->
            file.writeText("half")
            if (!isOnline) throw IOException()
            file.writeText("whole")
        }
        val media = ExportedMedia.of(video)
        assertTrue(runCatching { files.get("a.mp4", media) }.exceptionOrNull() is IOException)
        isOnline = true
        assertEquals("whole", files.get("a.mp4", media).readText())
    }
}
