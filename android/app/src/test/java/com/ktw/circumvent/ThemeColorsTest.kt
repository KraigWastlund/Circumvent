package com.ktw.circumvent

import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import com.ktw.circumvent.ui.theme.DarkColors
import com.ktw.circumvent.ui.theme.LightColors
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ThemeColorsTest {
    private val schemes = mapOf("light" to LightColors, "dark" to DarkColors)

    /** The plain backgrounds text can sit on. */
    private fun ColorScheme.backdrops() = mapOf(
        "background" to background,
        "surface" to surface,
        "surfaceVariant" to surfaceVariant,
        "surfaceBright" to surfaceBright,
        "surfaceContainerLowest" to surfaceContainerLowest,
        "surfaceContainerLow" to surfaceContainerLow,
        "surfaceContainer" to surfaceContainer,
        "surfaceContainerHigh" to surfaceContainerHigh,
        "surfaceContainerHighest" to surfaceContainerHighest,
    )

    @Test
    fun textAndIconsAreReadableOnEveryBackground() {
        schemes.forEach { (mode, scheme) ->
            val foregrounds = mapOf(
                "onSurface" to scheme.onSurface,
                "onBackground" to scheme.onBackground,
                "onSurfaceVariant" to scheme.onSurfaceVariant,
                "primary" to scheme.primary,
                "secondary" to scheme.secondary,
                "tertiary" to scheme.tertiary,
                "error" to scheme.error,
            )
            foregrounds.forEach { (name, text) ->
                scheme.backdrops().forEach { (behind, fill) -> assertReadable("$mode $name on $behind", text, fill) }
            }
        }
    }

    @Test
    fun textIsReadableOnColoredFills() {
        schemes.forEach { (mode, scheme) ->
            with(scheme) {
                listOf(
                    "primary" to (onPrimary to primary),
                    "primaryContainer" to (onPrimaryContainer to primaryContainer),
                    "secondary" to (onSecondary to secondary),
                    "secondaryContainer" to (onSecondaryContainer to secondaryContainer),
                    "tertiary" to (onTertiary to tertiary),
                    "tertiaryContainer" to (onTertiaryContainer to tertiaryContainer),
                    "error" to (onError to error),
                    "errorContainer" to (onErrorContainer to errorContainer),
                    "inverseSurface" to (inverseOnSurface to inverseSurface),
                    "inversePrimary" to (inversePrimary to inverseSurface),
                    "primaryFixed" to (onPrimaryFixed to primaryFixed),
                    "primaryFixedDim" to (onPrimaryFixedVariant to primaryFixedDim),
                    "secondaryFixedDim" to (onSecondaryFixedVariant to secondaryFixedDim),
                    "tertiaryFixedDim" to (onTertiaryFixedVariant to tertiaryFixedDim),
                )
            }.forEach { (name, pair) -> assertReadable("$mode $name", pair.first, pair.second) }
        }
    }

    @Test
    fun textIsReadableOnSelectedReactions() {
        schemes.forEach { (mode, scheme) ->
            val chip = scheme.primary.copy(alpha = 0.18f).compositeOver(scheme.background)
            assertReadable("$mode reaction count", scheme.onSurface, chip)
        }
    }

    @Test
    fun textIsReadableOnTheOpenChatsRow() {
        schemes.forEach { (mode, scheme) ->
            with(scheme) { listOf(onSurface, onSurfaceVariant, primary) }.forEach { text ->
                assertReadable("$mode open chat's row", text, scheme.secondaryContainer)
            }
        }
    }

    @Test
    fun textFieldBordersAreVisible() {
        schemes.forEach { (mode, scheme) ->
            val contrast = contrast(scheme.outline, scheme.background)
            assertTrue("$mode outline $contrast", contrast >= 3)
        }
    }

    /** Fails if a color is left out of the theme, or if a Material update adds one. */
    @Test
    fun noColorIsMaterialsDefault() {
        // White and black are the same in both.
        val neutral = setOf(Color.White.toArgb(), Color.Black.toArgb())
        mapOf(LightColors to lightColorScheme(), DarkColors to darkColorScheme()).forEach { (ours, default) ->
            val defaults = colors(default)
            assertTrue("found only ${defaults.size} colors", defaults.size >= 36)
            val same = colors(ours).filter { (name, argb) -> argb == defaults[name] && argb !in neutral }
            assertEquals(emptyMap<String, Int>(), same.filterKeys { it !in sharedErrorColors })
        }
    }

    @Test
    fun launchScreenMatchesTheTheme() {
        mapOf("values" to LightColors, "values-night" to DarkColors).forEach { (folder, scheme) ->
            val xml = File("src/main/res/$folder/theme_colors.xml").readText()
            assertEquals(hex(scheme.background), xmlColor(xml, "theme_background"))
            assertEquals(hex(scheme.primary), xmlColor(xml, "theme_primary"))
        }
    }

    /** Reds that Material and this app deliberately share. */
    private val sharedErrorColors = setOf("error", "onError", "errorContainer", "onErrorContainer")

    /** Every color in the scheme by name. Compose stores a `Color` as a `long`. */
    private fun colors(scheme: ColorScheme): Map<String, Int> =
        ColorScheme::class.java.declaredFields
            .filter { it.type == Long::class.javaPrimitiveType && !java.lang.reflect.Modifier.isStatic(it.modifiers) }
            .associate {
                it.isAccessible = true
                it.name to Color(it.getLong(scheme).toULong()).toArgb()
            }

    private fun hex(color: Color) = "#%06X".format(color.toArgb() and 0xFFFFFF)

    private fun xmlColor(xml: String, name: String) =
        Regex("""<color name="$name">(#\w+)</color>""").find(xml)?.groupValues?.get(1)

    private fun assertReadable(what: String, text: Color, fill: Color) {
        val contrast = contrast(text, fill)
        assertTrue("$what is %.2f:1".format(contrast), contrast >= 4.5)
    }

    private fun contrast(a: Color, b: Color): Double {
        val (dark, light) = listOf(a.luminance() + 0.05, b.luminance() + 0.05).sorted()
        return light / dark
    }
}
