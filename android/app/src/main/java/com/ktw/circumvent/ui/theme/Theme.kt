package com.ktw.circumvent.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.Color

// The app icon's colors, as on iPhone. White is unreadable on the orange, and the orange is
// too pale for text and icons in light mode, where [DarkOrange] takes its place.
private val Orange = Color(0xFFEFA33E)
private val DarkOrange = Color(0xFF854800)
private val NearBlack = Color(0xFF141518)
private val OffWhite = Color(0xFFF2F2F0)

// Every color is set: any left out would be Material's default purple or purple-gray.
// `background` is also in res/values/theme_colors.xml and its night version, for the launch screen.
// ThemeColorsTest checks all of this.

internal val LightColors = lightColorScheme(
    primary = DarkOrange,
    onPrimary = Color.White,
    primaryContainer = Orange,
    onPrimaryContainer = NearBlack,
    inversePrimary = Orange,
    secondary = Color(0xFF6B5B45),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFF6DFC0),
    onSecondaryContainer = Color(0xFF2A1C08),
    tertiary = Color(0xFF4F6340),
    onTertiary = Color.White,
    tertiaryContainer = Color(0xFFD2E9BB),
    onTertiaryContainer = Color(0xFF0E2004),
    background = Color(0xFFF7F4EF),
    onBackground = Color(0xFF1C1B19),
    surface = Color(0xFFF7F4EF),
    onSurface = Color(0xFF1C1B19),
    surfaceVariant = Color(0xFFE9E4DB),
    onSurfaceVariant = Color(0xFF4F4B44),
    surfaceTint = DarkOrange,
    inverseSurface = Color(0xFF2F3033),
    inverseOnSurface = OffWhite,
    error = Color(0xFFB3261E),
    onError = Color.White,
    errorContainer = Color(0xFFFFDAD6),
    onErrorContainer = Color(0xFF410002),
    outline = Color(0xFF7B766D),
    outlineVariant = Color(0xFFCDC7BC),
    scrim = Color.Black,
    surfaceBright = Color(0xFFF7F4EF),
    surfaceDim = Color(0xFFD9D5CD),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color(0xFFF2EEE8),
    surfaceContainer = Color(0xFFEDE9E2),
    surfaceContainerHigh = Color(0xFFE8E3DB),
    surfaceContainerHighest = Color(0xFFE2DDD5),
    primaryFixed = Color(0xFFFFDDB5),
    primaryFixedDim = Orange,
    onPrimaryFixed = NearBlack,
    onPrimaryFixedVariant = Color(0xFF5A3000),
    secondaryFixed = Color(0xFFF6DFC0),
    secondaryFixedDim = Color(0xFFDCC3A0),
    onSecondaryFixed = Color(0xFF2A1C08),
    onSecondaryFixedVariant = Color(0xFF54432A),
    tertiaryFixed = Color(0xFFD2E9BB),
    tertiaryFixedDim = Color(0xFFB6CD9F),
    onTertiaryFixed = Color(0xFF0E2004),
    onTertiaryFixedVariant = Color(0xFF394B29),
)

internal val DarkColors = darkColorScheme(
    primary = Orange,
    onPrimary = NearBlack,
    primaryContainer = Orange,
    onPrimaryContainer = NearBlack,
    inversePrimary = DarkOrange,
    secondary = Color(0xFFDCC3A0),
    onSecondary = Color(0xFF3C2D14),
    secondaryContainer = Color(0xFF54432A),
    onSecondaryContainer = Color(0xFFF6DFC0),
    tertiary = Color(0xFFB6CD9F),
    onTertiary = Color(0xFF233515),
    tertiaryContainer = Color(0xFF394B29),
    onTertiaryContainer = Color(0xFFD2E9BB),
    background = NearBlack,
    onBackground = OffWhite,
    surface = NearBlack,
    onSurface = OffWhite,
    surfaceVariant = Color(0xFF2A2B2F),
    onSurfaceVariant = Color(0xFFC5C5C3),
    surfaceTint = Orange,
    inverseSurface = OffWhite,
    inverseOnSurface = Color(0xFF2F3033),
    error = Color(0xFFFFB4AB),
    onError = Color(0xFF690005),
    errorContainer = Color(0xFF93000A),
    onErrorContainer = Color(0xFFFFDAD6),
    outline = Color(0xFF8F9094),
    outlineVariant = Color(0xFF45464B),
    scrim = Color.Black,
    surfaceBright = Color(0xFF3A3B40),
    surfaceDim = NearBlack,
    surfaceContainerLowest = Color(0xFF0E0F11),
    surfaceContainerLow = Color(0xFF1C1D20),
    surfaceContainer = Color(0xFF202125),
    surfaceContainerHigh = Color(0xFF2A2B2F),
    surfaceContainerHighest = Color(0xFF35363B),
    primaryFixed = Color(0xFFFFDDB5),
    primaryFixedDim = Orange,
    onPrimaryFixed = NearBlack,
    onPrimaryFixedVariant = Color(0xFF5A3000),
    secondaryFixed = Color(0xFFF6DFC0),
    secondaryFixedDim = Color(0xFFDCC3A0),
    onSecondaryFixed = Color(0xFF2A1C08),
    onSecondaryFixedVariant = Color(0xFF54432A),
    tertiaryFixed = Color(0xFFD2E9BB),
    tertiaryFixedDim = Color(0xFFB6CD9F),
    onTertiaryFixed = Color(0xFF0E2004),
    onTertiaryFixedVariant = Color(0xFF394B29),
)

@Composable
fun CircumventTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    val colors = if (darkTheme) DarkColors else LightColors
    MaterialTheme(colorScheme = colors) {
        // Text outside a Scaffold or Surface is otherwise black, even in dark mode.
        CompositionLocalProvider(LocalContentColor provides colors.onBackground, content = content)
    }
}
