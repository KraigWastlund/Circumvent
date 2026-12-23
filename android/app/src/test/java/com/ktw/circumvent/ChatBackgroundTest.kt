package com.ktw.circumvent

import androidx.compose.material3.ColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import com.ktw.circumvent.data.ChatBackgroundStore
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.BackgroundArea
import com.ktw.circumvent.model.BackgroundArea.Size
import com.ktw.circumvent.ui.composerFill
import com.ktw.circumvent.ui.glassBubbleColors
import com.ktw.circumvent.ui.isDark
import com.ktw.circumvent.ui.overPhoto
import com.ktw.circumvent.ui.panelColor
import com.ktw.circumvent.ui.theme.DarkColors
import com.ktw.circumvent.ui.theme.LightColors
import com.ktw.circumvent.ui.toColor
import com.ktw.circumvent.ui.toRgb
import com.ktw.circumvent.util.ChatBackgroundPaths
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.StickyNote
import com.ktw.circumvent.util.ThreadGlass
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import kotlin.math.abs

/** Most of these are the same as ChatBackgroundTests.swift on the iPhone. */
class ChatBackgroundTest {
    @get:Rule
    val temporary = TemporaryFolder()

    // Paths and mapping

    @Test
    fun newPathsAreValidAndUnique() {
        val first = ChatBackgroundPaths.newPath("alice_bob")
        assertEquals(first, ChatBackgroundPaths.validated(first, "alice_bob"))
        assertNotEquals(first, ChatBackgroundPaths.newPath("alice_bob"))
    }

    @Test
    fun refusesPathsOutsideTheChatsBackgroundFolder() {
        listOf(
            null, 1, "", "chats/other/background/a.jpg", "chats/c1/media/alice/a.jpg",
            "chats/c1/background/a.png", "chats/c1/background/a/b.jpg",
            "chats/c1/background/../a.jpg", "chats/c1/background/.jpg",
        ).forEach { assertNull("$it", ChatBackgroundPaths.validated(it, "c1")) }
    }

    private val chatFields = mapOf(
        "memberIds" to listOf("alice", "bob"), "createdBy" to "alice", "createdAt" to 1L, "updatedAt" to 1L,
    )

    private fun chat(vararg fields: Pair<String, Any>) = FirestoreMapper.chat("c1", chatFields + fields)!!

    @Test
    fun chatMappingReadsTheBackground() {
        assertNull(chat().backgroundPath)
        assertEquals(PATH, chat("backgroundPath" to PATH).backgroundPath)
        assertNull(chat("backgroundPath" to "chats/c2/background/a.jpg").backgroundPath)
    }

    @Test
    fun areaIsReadOnlyForItsOwnPhoto() {
        val area = BackgroundArea(0.25, 0.0, 0.5, 1.0)
        assertNull(chat("backgroundPath" to PATH).backgroundArea)
        assertEquals(area, chat("backgroundPath" to PATH, "backgroundArea" to area.wire(PATH)).backgroundArea)
        // An older app version replaced the photo, or removed it.
        val other = "chats/c1/background/b.jpg"
        assertNull(chat("backgroundPath" to other, "backgroundArea" to area.wire(PATH)).backgroundArea)
        assertNull(chat("backgroundArea" to area.wire(PATH)).backgroundArea)
        // Firestore gives whole numbers as Long.
        val whole = mapOf("path" to PATH, "x" to 0L, "y" to 0L, "width" to 1L, "height" to 1L)
        assertEquals(BackgroundArea(0.0, 0.0, 1.0, 1.0), BackgroundArea.fromWire(whole, PATH))
        listOf("x" to -0.1, "x" to 0.6, "width" to 0, "height" to Double.NaN, "y" to "0").forEach {
            assertNull("$it", BackgroundArea.fromWire(area.wire(PATH) + it, PATH))
        }
    }

    // Chosen area

    private val screens = listOf(
        Size(375.0, 667.0), Size(440.0, 956.0), Size(1032.0, 1376.0), Size(1376.0, 1032.0),
        Size(1080.0, 2400.0), Size(2400.0, 1080.0),
    )
    private val photos = listOf(Size(2048.0, 1536.0), Size(1536.0, 2048.0), Size(2048.0, 300.0))

    @Test
    fun withoutAnAreaThePhotoIsCenteredAndFillsTheScreen() {
        val shown = BackgroundArea.centered(photo = Size(2000.0, 1000.0), screen = Size(400.0, 800.0))
        assertSame(BackgroundArea(0.375, 0.0, 0.25, 1.0), shown)
    }

    @Test
    fun everyScreenIsFilledUndistortedWithTheChosenAreaInView() {
        for (photo in photos) for (editor in screens) for (zoom in listOf(1.0, 2.0, BackgroundArea.MAX_ZOOM)) {
            val chosen = BackgroundArea.centered(photo, editor).moved(zoom, 0.2, 0.7, 0.3, -0.1, photo, editor)
            // The rules refuse anything else.
            assertEquals(chosen, BackgroundArea.fromWire(chosen.wire(PATH), PATH))
            for (screen in screens) {
                val shown = chosen.visible(photo, screen)
                assertTrue(shown.x >= 0 && shown.y >= 0)
                assertTrue(shown.x + shown.width <= 1 + EXACT && shown.y + shown.height <= 1 + EXACT)
                assertEquals(
                    shown.width * photo.width / screen.width, shown.height * photo.height / screen.height, 1e-6,
                )
                // All of the area, unless the photo has to be cut to fill the screen.
                if (shown.width < BackgroundArea.centered(photo, screen).width - EXACT) {
                    assertTrue(shown.x <= chosen.x + EXACT && shown.y <= chosen.y + EXACT)
                    assertTrue(shown.x + shown.width >= chosen.x + chosen.width - EXACT)
                    assertTrue(shown.y + shown.height >= chosen.y + chosen.height - EXACT)
                }
            }
            // The same screen shows exactly what was set.
            assertSame(chosen, chosen.visible(photo, editor))
        }
    }

    @Test
    fun pinchKeepsThePointUnderTheFingersAndStopsAtTheLimits() {
        val square = Size(1000.0, 1000.0)
        val start = BackgroundArea.centered(square, square)
        fun moved(zoom: Double, dragX: Double = 0.0) = start.moved(zoom, 0.25, 0.5, dragX, 0.0, square, square)
        assertSame(BackgroundArea(0.125, 0.25, 0.5, 0.5), moved(2.0))
        // Dragging right shows more of the left, up to the photo's edge.
        assertEquals(0.075, moved(2.0, dragX = 0.1).x, EXACT)
        assertEquals(0.0, moved(2.0, dragX = 5.0).x, EXACT)
        assertEquals(1 / BackgroundArea.MAX_ZOOM, moved(100.0).width, EXACT)
        assertSame(start, moved(0.1))
    }

    private fun assertSame(expected: BackgroundArea, actual: BackgroundArea) {
        assertEquals(expected.x, actual.x, EXACT)
        assertEquals(expected.y, actual.y, EXACT)
        assertEquals(expected.width, actual.width, EXACT)
        assertEquals(expected.height, actual.height, EXACT)
    }

    // Readability

    private val colors = (0..255 step 51).flatMap { r ->
        (0..255 step 51).flatMap { g -> (0..255 step 51).map { b -> RgbColor(r, g, b) } }
    }
    private val senders = colors + AvatarPalette.colors.map { RgbColor.parse(it)!! }
    private val schemes = mapOf("light" to LightColors, "dark" to DarkColors)

    /** The colors a photo can have behind the messages. */
    private fun photos(scheme: ColorScheme): List<Color> = colors.map {
        val dimming = if (scheme.isDark) ThreadGlass.DARK_MODE_DIMMING else 0.0
        it.mixedWith(RgbColor(0, 0, 0), dimming).toColor()
    }

    /** Checks the colors that the screen draws, over every photo. */
    private fun assertReadable(what: String, text: Color, fill: Color, photos: List<Color>, atLeast: Double = 4.5) {
        val worst = photos.minOf {
            val seen = fill.compositeOver(it)
            text.compositeOver(seen).toRgb().contrastWith(seen.toRgb())
        }
        // Colors on screen are whole numbers, which moves the contrast a tiny bit.
        assertTrue("$what is %.2f:1".format(worst), worst >= atLeast - 0.05)
    }

    @Test
    fun bubbleTextIsReadableOverAnyPhoto() {
        val photos = photos(LightColors)
        senders.forEach {
            val bubble = glassBubbleColors(it.hex)!!
            assertReadable("bubble ${it.hex}", bubble.text, bubble.fill, photos)
            assertReadable("play button ${it.hex}", bubble.solid, bubble.text, photos)
        }
        listOf(null, "", "teal").forEach { assertNull(glassBubbleColors(it)) }
    }

    @Test
    fun textAndSmallPrintAreReadableOnPanelsOverAnyPhoto() {
        schemes.forEach { (mode, plain) ->
            val scheme = plain.overPhoto()
            assertEquals(plain.isDark, scheme.isDark)
            assertEquals(scheme.surfaceVariant, scheme.panelColor())
            val photos = photos(scheme)
            (listOf(null) + senders).forEach { tint ->
                val panel = scheme.panelColor(tint)
                val what = "$mode ${tint?.hex}"
                assertReadable("$what text", scheme.onSurface, panel, photos)
                assertReadable("$what small print", scheme.onSurfaceVariant, panel, photos)
            }
            // A reaction or a failed photo inside a tinted message.
            val inside = senders.flatMap { tint -> photos.map { scheme.panelColor(tint).compositeOver(it) } }
            assertReadable("$mode reaction", scheme.onSurface, scheme.surfaceVariant, inside)
            assertReadable("$mode failed photo", scheme.onSurfaceVariant, scheme.surfaceVariant, inside)
        }
    }

    @Test
    fun handwritingIsReadableOnPaperOverAnyPhoto() {
        val photos = photos(LightColors)
        val caption = Color.Black.copy(alpha = ThreadGlass.CAPTION_OPACITY.toFloat())
        (StickyNote.Paper.entries.map { it.color } + StickyNote.deletedPaper).forEach {
            val paper = ThreadGlass.paper(it).toColor().copy(alpha = ThreadGlass.PAPER_OPACITY.toFloat())
            assertReadable("paper ${it.hex}", caption, paper, photos)
        }
    }

    @Test
    fun messageBoxAndItsButtonsAreReadableOverAnyPhoto() {
        schemes.forEach { (mode, plain) ->
            val scheme = plain.overPhoto()
            val bar = scheme.background.copy(alpha = ThreadGlass.BAR_OPACITY.toFloat())
            val photos = photos(scheme)
            listOf(photos, photos.map { bar.compositeOver(it) }).forEach { behind ->
                val fill = composerFill(scheme.isDark)
                assertReadable("$mode message", scheme.onSurface, fill, behind)
                assertReadable("$mode placeholder", scheme.onSurfaceVariant, fill, behind)
                // Icons need less.
                assertReadable("$mode button", scheme.primary, fill, behind, atLeast = 3.0)
                assertReadable("$mode cancel recording", scheme.error, fill, behind, atLeast = 3.0)
            }
        }
        // The photo shows through the bar itself.
        assertTrue(ThreadGlass.BAR_OPACITY < ThreadGlass.COMPOSER_OPACITY)
    }

    @Test
    fun bubblesOverAPhotoKeepTheSendersColor() {
        val picked = AvatarPalette.colors + listOf("#FF0000", "#0000FF", "#FF00FF", "#007AFF", "#34C759", "#FF9500")
        picked.map { RgbColor.parse(it)!! }.forEach {
            val drawn = ThreadGlass.bubble(it)
            listOf(it.red to drawn.red, it.green to drawn.green, it.blue to drawn.blue).forEach { (from, to) ->
                assertTrue("${it.hex} became ${drawn.hex}", abs(from - to) <= 0.16 * 255)
            }
        }
        assertEquals(
            AvatarPalette.colors.size,
            AvatarPalette.colors.map { ThreadGlass.bubble(RgbColor.parse(it)!!) }.toSet().size,
        )
    }

    // Store

    private val folder by lazy { File(temporary.root, "chat-backgrounds") }
    private val offline: suspend (String, File) -> Unit = { _, _ -> throw IOException("offline") }

    private fun store(download: suspend (String, File) -> Unit) = ChatBackgroundStore(
        folder,
        decode = { bytes -> String(bytes).takeIf { it.startsWith("photo") } },
        download = download,
    )

    private fun files() = folder.walk().filter { it.isFile }.map { it.name }.toList()

    @Test
    fun keepsOnlyTheLatestPhotoOfAChatAndOpensItOffline() = runTest {
        val online = store { path, file -> file.writeText("photo $path") }
        assertEquals("photo $PATH", online.image(PATH, "c1"))
        assertEquals("photo $PATH", online.cached(PATH))
        val next = "chats/c1/background/b.jpg"
        online.store("photo b".toByteArray(), next, "c1")
        online.store("photo other".toByteArray(), "chats/c10/background/c.jpg", "c10")
        assertEquals(setOf("b.jpg", "c.jpg"), files().toSet())

        // After a restart, without a connection.
        val restarted = store(offline)
        assertNull(restarted.cached(next))
        assertEquals("photo b", restarted.image(next, "c1"))
        assertNotNull(restarted.cached(next))
        assertNull(restarted.image(PATH, "c1"))

        restarted.remove("c1")
        assertEquals(listOf("c.jpg"), files())
    }

    @Test
    fun aFailedOrBrokenDownloadIsTriedAgainAndKeepsTheOldPhoto() = runTest {
        store(offline).store("photo old".toByteArray(), PATH, "c1")
        val next = "chats/c1/background/b.jpg"
        assertNull(store(offline).image(next, "c1"))
        assertNull(store { _, file -> file.writeText("not a picture") }.image(next, "c1"))
        assertEquals(listOf("a.jpg"), files())
        assertEquals("photo new", store { _, file -> file.writeText("photo new") }.image(next, "c1"))
        assertEquals(listOf("b.jpg"), files())
    }

    @Test
    fun aDamagedFileIsDownloadedAgain() = runTest {
        File(folder, "c1").mkdirs()
        File(folder, "c1/a.jpg").writeText("half a")
        assertEquals("photo a", store { _, file -> file.writeText("photo a") }.image(PATH, "c1"))
    }

    @Test
    fun onlyAFewPhotosStayInMemory() = runTest {
        val store = store(offline)
        val paths = (1..4).map { "chats/c$it/background/a.jpg" }
        paths.forEachIndexed { index, path -> store.store("photo".toByteArray(), path, "c${index + 1}") }
        assertNull(store.cached(paths.first()))
        assertFalse(paths.drop(1).any { store.cached(it) == null })
    }

    private companion object {
        const val PATH = "chats/c1/background/a.jpg"
        const val EXACT = 1e-9
    }
}
