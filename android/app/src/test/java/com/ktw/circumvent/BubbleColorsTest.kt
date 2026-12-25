package com.ktw.circumvent

import androidx.compose.ui.graphics.Color
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.BubbleTextPalette
import com.ktw.circumvent.ui.BubbleColors
import com.ktw.circumvent.ui.glassBubbleColors
import com.ktw.circumvent.ui.profileBubbleColors
import com.ktw.circumvent.util.RgbColor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BubbleColorsTest {
    @Test
    fun lightColorsGetBlackTextAndDarkColorsGetWhite() {
        listOf("#FFFFFF", "#FEFEFE", "#FFFF00", "#8FCBB4").forEach {
            assertEquals(it, Color.Black, profileBubbleColors(it)?.text)
        }
        listOf("#000000", "#010101", "#00007F", "#2E6150").forEach {
            assertEquals(it, Color.White, profileBubbleColors(it)?.text)
        }
    }

    @Test
    fun textIsReadableOnEveryColor() {
        val colors = (0..255 step 5).flatMap { r ->
            (0..255 step 5).flatMap { g -> (0..255 step 5).map { b -> RgbColor(r, g, b) } }
        } + AvatarPalette.colors.map { RgbColor.parse(it)!! }
        colors.forEach {
            val contrast = if (it.prefersDarkText) 21 / it.contrastWithWhite else it.contrastWithWhite
            assertTrue("${it.hex} $contrast", contrast >= 4.5)
        }
    }

    @Test
    fun fillIsExactlyThePickedColor() {
        assertEquals(BubbleColors(Color(0xFF12ABEF), Color.Black), profileBubbleColors("#12abEF"))
        AvatarPalette.colors.forEach {
            assertEquals(Color(0xFF000000 or it.drop(1).toLong(16)), profileBubbleColors(it)?.fill)
        }
    }

    @Test
    fun missingOrInvalidColorsFallBack() {
        listOf(null, "", "teal", "#FFF").forEach { assertNull(profileBubbleColors(it)) }
    }

    @Test
    fun aPickedFontColorIsUsedExactly() {
        val yellow = Color(0xFFFFE680)
        assertEquals(yellow, profileBubbleColors("#2E6150", "#ffe680")?.text)
        assertEquals(yellow, glassBubbleColors("#2E6150", "#FFE680")?.text)
        // The bubble itself stays the same.
        assertEquals(profileBubbleColors("#2E6150")?.fill, profileBubbleColors("#2E6150", "#FFE680")?.fill)
        assertEquals(glassBubbleColors("#2E6150")?.fill, glassBubbleColors("#2E6150", "#FFE680")?.fill)
    }

    @Test
    fun withoutAValidFontColorItIsAuto() {
        listOf(null, "", "yellow", "#FFF").forEach {
            assertEquals(profileBubbleColors("#2E6150"), profileBubbleColors("#2E6150", it))
            assertEquals(glassBubbleColors("#FFFF00"), glassBubbleColors("#FFFF00", it))
        }
    }

    @Test
    fun warnsOnlyAboutPickedColorsThatHardlyStandOut() {
        assertTrue(BubbleTextPalette.isHardToRead("#2E6150", "#2E6150"))
        assertTrue(BubbleTextPalette.isHardToRead("#000000", "#14213D"))
        assertFalse(BubbleTextPalette.isHardToRead("#FFFFFF", "#2E6150"))
        assertFalse(BubbleTextPalette.isHardToRead(null, "#2E6150"))
    }

    @Test
    fun everyBubbleColorHasSeveralReadableFontColors() {
        AvatarPalette.colors.forEach { bubble ->
            val readable = BubbleTextPalette.presets.count { !BubbleTextPalette.isHardToRead(it.hex, bubble) }
            assertTrue("$bubble $readable", readable >= 4)
        }
    }
}
