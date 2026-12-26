package com.ktw.circumvent

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.ImageSizing
import com.ktw.circumvent.util.MediaDuration
import com.ktw.circumvent.util.MediaViewerPages
import com.ktw.circumvent.util.MediaViewerTarget
import com.ktw.circumvent.util.PhotoSwipeDismiss
import com.ktw.circumvent.util.PhotoZoom
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MediaViewingTest {
    private val screen = Size(1000f, 2000f)
    private val photo = Size(2000f, 2000f)
    private val center = Offset(500f, 1000f)

    private fun message(type: MessageType, path: String?, thumbnail: String? = null) =
        Message("m", "c", "alice", type, mediaPath = path, thumbnailPath = thumbnail, createdAtEpochMs = 1)

    @Test
    fun onlyMediaWithAFileOpens() {
        assertEquals(MediaViewerTarget.Photo("a.jpg", "t.jpg"), MediaViewerTarget.of(message(MessageType.IMAGE, "a.jpg", "t.jpg")))
        assertEquals("a.jpg", MediaViewerTarget.of(message(MessageType.IMAGE, "a.jpg"))?.previewPath)
        assertNull(MediaViewerTarget.of(message(MessageType.VIDEO, "a.mp4"))?.previewPath)
        assertNull(MediaViewerTarget.of(message(MessageType.IMAGE, null)))
        assertNull(MediaViewerTarget.of(message(MessageType.VIDEO, "")))
        assertNull(MediaViewerTarget.of(message(MessageType.TEXT, "a.jpg")))
    }

    @Test
    fun bubbleKeepsTheShape() {
        assertEquals(ImageSizing.Size(240, 180), ImageSizing.bubbleSize(2048, 1536))
        assertEquals(ImageSizing.Size(180, 320), ImageSizing.bubbleSize(720, 1280))
        assertEquals(ImageSizing.Size(240, 240), ImageSizing.bubbleSize(null, 100))
        assertEquals(ImageSizing.Size(240, 240), ImageSizing.bubbleSize(0, 100))
        assertEquals(ImageSizing.Size(240, 48), ImageSizing.bubbleSize(20000, 1))
    }

    @Test
    fun decodingShrinksOnlyWhatIsTooBig() {
        assertEquals(1, ImageSizing.sampleSize(480, 360, 720))
        assertEquals(2, ImageSizing.sampleSize(2048, 1536, 720))
        assertEquals(1, ImageSizing.sampleSize(2048, 1536, 2048))
        assertEquals(4, ImageSizing.sampleSize(3000, 8192, 2048))
        // What BitmapFactory reports for a file that isn't a picture.
        assertEquals(1, ImageSizing.sampleSize(-1, -1, 720))
    }

    @Test
    fun durationLabels() {
        assertEquals("0:00", MediaDuration.label(-1.0))
        assertEquals("0:07", MediaDuration.label(7.9))
        assertEquals("1:05", MediaDuration.label(65.0))
    }

    @Test
    fun onlyADownwardDragOnAnUnzoomedPhotoClosesIt() {
        assertTrue(PhotoSwipeDismiss.shouldBegin(Offset(5f, 20f), 1f))
        assertFalse(PhotoSwipeDismiss.shouldBegin(Offset(5f, 20f), 1.5f))
        assertFalse(PhotoSwipeDismiss.shouldBegin(Offset(20f, 5f), 1f))
        assertFalse(PhotoSwipeDismiss.shouldBegin(Offset(0f, -20f), 1f))
    }

    @Test
    fun shortSwipeSpringsBack() {
        assertFalse(PhotoSwipeDismiss.shouldDismiss(80f, 100f))
        assertTrue(PhotoSwipeDismiss.shouldDismiss(130f, 0f))
        assertTrue(PhotoSwipeDismiss.shouldDismiss(30f, 900f))
        assertFalse(PhotoSwipeDismiss.shouldDismiss(10f, 900f))
        assertFalse(PhotoSwipeDismiss.shouldDismiss(200f, -300f))
        assertEquals(1f, PhotoSwipeDismiss.backgroundAlpha(0f), 0f)
        assertEquals(0f, PhotoSwipeDismiss.backgroundAlpha(900f), 0f)
    }

    @Test
    fun zoomStaysBetweenOneAndFive() {
        assertEquals(PhotoZoom(), PhotoZoom().transformed(0.5f, center, Offset(40f, 40f), photo, screen))
        assertEquals(5f, PhotoZoom().transformed(20f, center, Offset.Zero, photo, screen).scale, 0f)
    }

    @Test
    fun pinchKeepsThePointUnderTheFingers() {
        val zoomed = PhotoZoom().transformed(4f, Offset(600f, 1100f), Offset.Zero, photo, screen)
        assertEquals(Offset(-300f, -300f), zoomed.offset)
    }

    @Test
    fun panStopsAtThePhotosEdges() {
        // Fitted to 1000 x 1000, so at 2.5x it is 2500 wide and high.
        val zoomed = PhotoZoom(2.5f).transformed(1f, center, Offset(9000f, -9000f), photo, screen)
        assertEquals(Offset(750f, -250f), zoomed.offset)
    }

    @Test
    fun doubleTapZoomsInAndBackOut() {
        val zoomed = PhotoZoom().toggled(center, photo, screen)
        assertEquals(PhotoZoom(2.5f), zoomed)
        assertEquals(PhotoZoom(), zoomed.toggled(center, photo, screen))
    }

    @Test
    fun sidewaysDragPansUntilThePhotosEdge() {
        assertFalse(PhotoZoom().canPanSideways(50f, photo, screen))
        val middle = PhotoZoom(2.5f)
        assertTrue(middle.canPanSideways(50f, photo, screen))
        assertTrue(middle.canPanSideways(-50f, photo, screen))
        val leftEdge = middle.transformed(1f, center, Offset(9000f, 0f), photo, screen)
        assertFalse(leftEdge.canPanSideways(50f, photo, screen))
        assertTrue(leftEdge.canPanSideways(-50f, photo, screen))
        // Zoomed in, but still narrower than the screen.
        assertFalse(PhotoZoom(1.5f).canPanSideways(50f, Size(500f, 2000f), screen))
    }

    @Test
    fun viewerHasThePhotosAndVideosInChatOrder() {
        val messages = listOf(
            message(MessageType.IMAGE, "a.jpg").copy(id = "1"),
            message(MessageType.TEXT, null).copy(id = "2"),
            message(MessageType.VIDEO, "b.mp4", "b.jpg").copy(id = "3"),
            message(MessageType.IMAGE, "c.jpg").copy(id = "4", isDeleted = true),
            message(MessageType.AUDIO, "d.m4a").copy(id = "5"),
            message(MessageType.IMAGE, "e.jpg").copy(id = "6"),
            message(MessageType.IMAGE, "e.jpg").copy(id = "6"),
        )
        val items = MediaViewerPages.of(messages)
        assertEquals(listOf("1", "3", "6"), items.map { it.messageId })
        assertEquals(MediaViewerTarget.Video("b.mp4", "b.jpg"), items[1].target)
        assertEquals("2 of 3", MediaViewerPages.positionLabel(1, items.size))
    }

    @Test
    fun olderMessagesLoadNearTheOldestPhoto() {
        assertTrue(MediaViewerPages.shouldLoadOlder(index = 0, pagesSearched = 0))
        assertTrue(MediaViewerPages.shouldLoadOlder(index = 1, pagesSearched = 2))
        assertFalse(MediaViewerPages.shouldLoadOlder(index = 2, pagesSearched = 0))
        assertFalse(MediaViewerPages.shouldLoadOlder(index = 0, pagesSearched = 3))
        assertFalse(MediaViewerPages.shouldLoadOlder(index = -1, pagesSearched = 0))
    }
}
