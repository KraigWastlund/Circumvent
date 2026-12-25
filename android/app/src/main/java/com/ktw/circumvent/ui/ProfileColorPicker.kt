package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.util.HsvColor
import com.ktw.circumvent.util.RgbColor
import kotlin.math.roundToInt

/** The preset colors, and a row that opens a picker for any other color. */
@Composable
fun ProfileColorPicker(name: String, selected: String, onSelect: (String) -> Unit) {
    var isPicking by rememberSaveable { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 16.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .clickable(onClickLabel = "pick any color", role = Role.Button) { isPicking = true }
                .semantics { stateDescription = AvatarPalette.preset(selected)?.name ?: "Custom" },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Profile color", modifier = Modifier.weight(1f))
            Text(
                "Pick any color",
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(horizontal = 12.dp),
            )
            Swatch(selected)
        }
        Row(
            modifier = Modifier
                .horizontalScroll(rememberScrollState())
                .selectableGroup(),
        ) {
            PresetSwatches(AvatarPalette.presets, selected, onSelect)
        }
    }

    if (isPicking) {
        ColorDialog(
            title = "Profile color",
            initial = RgbColor.parse(selected) ?: RgbColor.parse(AvatarPalette.colors.first())!!,
            preview = { AvatarCircle(name, it, 84) },
            onDismiss = { isPicking = false },
            onDone = {
                isPicking = false
                onSelect(it)
            },
        )
    }
}

/** One round button for each color, in a selectable group. */
@Composable
internal fun PresetSwatches(presets: List<AvatarPalette.Preset>, selected: String?, onSelect: (String) -> Unit) {
    presets.forEach { preset ->
        val isSelected = preset.hex.equals(selected, ignoreCase = true)
        Box(
            modifier = Modifier
                .size(48.dp)
                .clip(CircleShape)
                .selectable(selected = isSelected, role = Role.RadioButton) { onSelect(preset.hex) }
                .semantics { contentDescription = preset.name },
            contentAlignment = Alignment.Center,
        ) {
            if (isSelected) {
                Box(
                    Modifier
                        .size(38.dp)
                        .border(2.dp, MaterialTheme.colorScheme.onSurface, CircleShape),
                )
            }
            Swatch(preset.hex)
        }
    }
}

@Composable
internal fun Swatch(hex: String) {
    Box(
        Modifier
            .size(28.dp)
            .clip(CircleShape)
            .background(parseHex(hex))
            // Keeps a color close to the background visible.
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape),
    )
}

/** @param preview Shows the color picked so far, in hexadecimal. */
@Composable
internal fun ColorDialog(
    title: String,
    initial: RgbColor,
    preview: @Composable (String) -> Unit,
    onDismiss: () -> Unit,
    onDone: (String) -> Unit,
) {
    val start = remember { HsvColor.from(initial) }
    // Kept as hue, saturation and brightness, because black, white and grays have no hue to
    // read back from the color itself.
    var hue by rememberSaveable { mutableFloatStateOf(start.hue) }
    var saturation by rememberSaveable { mutableFloatStateOf(start.saturation) }
    var brightness by rememberSaveable { mutableFloatStateOf(start.brightness) }
    val color = HsvColor(hue, saturation, brightness)
    val hex = color.toRgb().hex

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                preview(hex)
                ColorSlider(
                    label = "Color",
                    value = hue,
                    range = 0f..360f,
                    spoken = color.hueName,
                    track = (0..6).map { HsvColor(it * 60f, 1f, 1f) },
                    thumb = HsvColor(hue, 1f, 1f),
                    onChange = { hue = it },
                )
                ColorSlider(
                    label = "Saturation",
                    value = saturation,
                    range = 0f..1f,
                    spoken = "${(saturation * 100).roundToInt()} percent",
                    track = listOf(color.copy(saturation = 0f), color.copy(saturation = 1f)),
                    thumb = color,
                    onChange = { saturation = it },
                )
                ColorSlider(
                    label = "Brightness",
                    value = brightness,
                    range = 0f..1f,
                    spoken = "${(brightness * 100).roundToInt()} percent",
                    track = listOf(color.copy(brightness = 0f), color.copy(brightness = 1f)),
                    thumb = color,
                    onChange = { brightness = it },
                )
            }
        },
        confirmButton = { TextButton(onClick = { onDone(hex) }) { Text("Done") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ColorSlider(
    label: String,
    value: Float,
    range: ClosedFloatingPointRange<Float>,
    spoken: String,
    track: List<HsvColor>,
    thumb: HsvColor,
    onChange: (Float) -> Unit,
) {
    Column(
        Modifier
            .fillMaxWidth()
            .padding(top = 12.dp),
    ) {
        Text(label, style = MaterialTheme.typography.labelLarge)
        Slider(
            value = value,
            onValueChange = onChange,
            valueRange = range,
            modifier = Modifier.semantics {
                contentDescription = label
                stateDescription = spoken
            },
            thumb = {
                Box(
                    Modifier
                        .size(28.dp)
                        .clip(CircleShape)
                        .background(thumb.toColor())
                        .border(3.dp, Color.White, CircleShape)
                        .border(1.dp, MaterialTheme.colorScheme.outline, CircleShape),
                )
            },
            track = {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .height(16.dp)
                        .clip(CircleShape)
                        .background(Brush.horizontalGradient(track.map { it.toColor() }))
                        .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape),
                )
            },
        )
    }
}

private fun HsvColor.toColor(): Color = toRgb().let { Color(it.red, it.green, it.blue) }
