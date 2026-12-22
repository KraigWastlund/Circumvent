package com.ktw.circumvent.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

private val LightColors = lightColorScheme(
    primary = Color(0xFF2E6150),
    onPrimary = Color.White,
    secondary = Color(0xFF4F6F64),
    background = Color(0xFFF7F4EF),
    surface = Color(0xFFF7F4EF),
)

private val DarkColors = darkColorScheme(
    primary = Color(0xFF8FCBB4),
    onPrimary = Color(0xFF003828),
    secondary = Color(0xFFB4CCC2),
    background = Color(0xFF121412),
    surface = Color(0xFF121412),
)

@Composable
fun CircumventTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    MaterialTheme(
        colorScheme = if (darkTheme) DarkColors else LightColors,
        content = content,
    )
}
