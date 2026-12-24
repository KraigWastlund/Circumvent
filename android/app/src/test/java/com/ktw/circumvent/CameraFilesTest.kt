package com.ktw.circumvent

import com.ktw.circumvent.data.CameraFiles
import com.ktw.circumvent.util.MediaKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class CameraFilesTest {
    @get:Rule
    val temporary = TemporaryFolder()

    private val folder by lazy { File(temporary.root, "chat-camera") }
    private val files by lazy { CameraFiles(folder) }

    @Test
    fun namesTellPhotosFromVideos() {
        // `MediaOutbox` learns the kind from the type that FileProvider gets from the name.
        assertEquals("jpg", files.create(MediaKind.IMAGE).extension)
        assertEquals("mp4", files.create(MediaKind.VIDEO).extension)
    }

    @Test
    fun deletesAFileOnceItIsSentOrDiscarded() {
        val first = files.create(MediaKind.IMAGE)
        val second = files.create(MediaKind.IMAGE)
        files.keepForSending("first", first)
        files.keepForSending("second", second)
        assertEquals(second, files.file("second"))
        assertEquals(null, files.file("picked from the library"))
        files.release("first")
        files.release("picked from the library")
        assertFalse(first.exists())
        assertTrue(second.exists())
    }

    @Test
    fun leftoversGoButNotWhatIsStillNeeded() {
        files.deleteLeftovers(waiting = null)
        val leftover = files.create(MediaKind.VIDEO)
        val sending = files.create(MediaKind.VIDEO)
        val waiting = files.create(MediaKind.IMAGE)
        files.keepForSending("sending", sending)
        // The path is saved while the camera is open, so it comes back as another File.
        files.deleteLeftovers(File(waiting.path))
        assertFalse(leftover.exists())
        assertTrue(sending.exists())
        assertTrue(waiting.exists())
    }
}
