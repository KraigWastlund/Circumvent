package com.ktw.circumvent

import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.util.HsvColor
import com.ktw.circumvent.util.RgbColor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProfileColorTest {
    private val everyFewColors = (0..255 step 5).flatMap { r ->
        (0..255 step 5).flatMap { g -> (0..255 step 5).map { b -> RgbColor(r, g, b) } }
    }

    @Test
    fun hexIsAlwaysSixUppercaseDigits() {
        assertEquals("#00050F", RgbColor(0, 5, 15).hex)
        assertEquals("#FFFFFF", RgbColor(255, 255, 255).hex)
    }

    @Test
    fun parsesSavedColorsAndRejectsOthers() {
        assertEquals(RgbColor(0x12, 0xAB, 0xEF), RgbColor.parse("#12abEF"))
        listOf("", "#FFF", "#FF112233", "-12345", "#GGGGGG").forEach { assertNull(it, RgbColor.parse(it)) }
    }

    @Test
    fun aSavedColorOpensInThePickerUnchanged() {
        everyFewColors.forEach { assertEquals(it, HsvColor.from(it).toRgb()) }
        AvatarPalette.colors.forEach { hex ->
            assertEquals(hex, HsvColor.from(RgbColor.parse(hex)!!).toRgb().hex)
        }
    }

    @Test
    fun hueSliderEndsAreBothRed() {
        assertEquals("#FF0000", HsvColor(0f, 1f, 1f).toRgb().hex)
        assertEquals("#FF0000", HsvColor(360f, 1f, 1f).toRgb().hex)
        assertEquals("Red", HsvColor(360f, 1f, 1f).hueName)
        assertEquals("Blue", HsvColor(240f, 1f, 1f).hueName)
    }

    @Test
    fun presetsHaveNamesWhateverTheCase() {
        assertEquals("Teal", AvatarPalette.preset("#2e6150")?.name)
        assertNull(AvatarPalette.preset("#123456"))
        assertEquals(8, AvatarPalette.presets.map { it.name }.toSet().size)
    }

    @Test
    fun initialsAreReadableOnEveryColor() {
        AvatarPalette.colors.forEach { assertFalse(it, AvatarPalette.usesDarkInitials(it)) }
        assertTrue(AvatarPalette.usesDarkInitials("#FFFFFF"))
        assertTrue(AvatarPalette.usesDarkInitials("#FFFF00"))
        everyFewColors.forEach {
            val white = it.contrastWithWhite
            val contrast = if (AvatarPalette.usesDarkInitials(it.hex)) 21 / white else white
            assertTrue("${it.hex} $contrast", contrast >= 3)
        }
    }
}
