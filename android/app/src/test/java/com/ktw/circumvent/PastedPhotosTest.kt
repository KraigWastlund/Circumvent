package com.ktw.circumvent

import com.ktw.circumvent.data.CameraFiles
import com.ktw.circumvent.data.PastedPhotos
import com.ktw.circumvent.util.PastedContent
import com.ktw.circumvent.util.PastedContent.Item
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.io.InputStream

class PastedPhotosTest {
    @get:Rule
    val temporary = TemporaryFolder()

    private val folder by lazy { File(temporary.root, "chat-camera") }
    private val files by lazy { CameraFiles(folder) }

    private fun photos(open: (String) -> InputStream?) = PastedPhotos(files, sourceOf = File::getPath, open = open)

    private fun pictures(vararg items: Item, clipTypes: List<String> = emptyList()) =
        PastedContent(items.toList(), clipTypes).pictures

    @Test
    fun findsPictures() {
        assertEquals(listOf("a"), pictures(Item(uri = "a", type = "image/png")))
        // Only the keyboard says what it is.
        assertEquals(listOf("a"), pictures(Item(uri = "a"), clipTypes = listOf("image/webp")))
        assertEquals(
            listOf("a", "c"),
            pictures(
                Item(uri = "a", type = "image/jpeg"),
                Item(uri = "b", type = "video/mp4"),
                Item(uri = "c", type = "image/gif"),
                clipTypes = listOf("image/jpeg", "video/mp4", "image/gif"),
            ),
        )
        assertTrue(pictures(Item(uri = "a", type = "application/pdf")).isEmpty())
        assertTrue(pictures(Item(uri = "a"), clipTypes = listOf("text/uri-list")).isEmpty())
        assertEquals(10, pictures(*Array(12) { Item(uri = "$it", type = "image/png") }).size)
    }

    @Test
    fun textWinsOverAPicture() {
        val picture = Item(uri = "a", type = "image/png")
        assertTrue(pictures(Item(text = "Hello"), picture).isEmpty())
        assertTrue(pictures(Item(text = "Hello", uri = "a", type = "image/png")).isEmpty())
        assertEquals(listOf("a"), pictures(Item(text = " "), picture))
        assertTrue(PastedContent(listOf(Item(text = "Hello")), listOf("text/plain")).hasText)
        assertFalse(PastedContent(listOf(picture), listOf("image/png")).hasText)
    }

    @Test
    fun copyStaysUntilItIsSent() = runTest {
        val source = photos { address -> address.byteInputStream() }.copy("picture")!!
        assertEquals("picture", File(source).readText())
        files.deleteLeftovers(waiting = null)
        assertTrue(File(source).exists())
        files.release(source)
        assertFalse(File(source).exists())
    }

    @Test
    fun unreadablePictureLeavesNothingBehind() = runTest {
        assertNull(photos { throw SecurityException("No access") }.copy("a"))
        assertNull(photos { throw IOException("Gone") }.copy("a"))
        assertNull(photos { null }.copy("a"))
        assertNull(photos { "".byteInputStream() }.copy("a"))
        assertTrue(folder.listFiles().orEmpty().isEmpty())
    }
}
