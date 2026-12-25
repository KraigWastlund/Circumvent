package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.BubbleTextPalette
import com.ktw.circumvent.util.RgbColor

/**
 * The font color of the person's message bubbles, with a bubble to try it on.
 *
 * @param bubbleHex Their profile color, which is also the color of the bubble.
 * @param selected Null is Auto, black or white, whichever reads better.
 */
@Composable
fun FontColorPicker(bubbleHex: String, selected: String?, onSelect: (String?) -> Unit) {
    var isPicking by rememberSaveable { mutableStateOf(false) }
    val shown = (profileBubbleColors(bubbleHex, selected) ?: defaultBubbleColors(outgoing = true)).text.toRgb()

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
                .semantics {
                    stateDescription = if (selected == null) "Auto" else BubbleTextPalette.preset(selected)?.name ?: "Custom"
                },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Font color", modifier = Modifier.weight(1f))
            Text(
                "Pick any color",
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(horizontal = 12.dp),
            )
            Swatch(shown.hex)
        }
        Row(
            modifier = Modifier
                .horizontalScroll(rememberScrollState())
                .selectableGroup(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            FilterChip(
                selected = selected == null,
                onClick = { onSelect(null) },
                label = { Text("Auto") },
                modifier = Modifier.padding(end = 8.dp),
            )
            PresetSwatches(BubbleTextPalette.presets, selected, onSelect)
        }
        BubblePreview(bubbleHex, selected, Modifier.align(Alignment.End).padding(top = 8.dp))
    }

    if (isPicking) {
        ColorDialog(
            title = "Font color",
            initial = selected?.let(RgbColor::parse) ?: shown,
            preview = { BubblePreview(bubbleHex, it) },
            onDismiss = { isPicking = false },
            onDone = {
                isPicking = false
                onSelect(it)
            },
        )
    }
}

/** A message as everyone in a chat sees it, and a warning when its words are hard to read. */
@Composable
private fun BubblePreview(bubbleHex: String, textHex: String?, modifier: Modifier = Modifier) {
    val colors = profileBubbleColors(bubbleHex, textHex) ?: defaultBubbleColors(outgoing = true)
    Column(modifier, horizontalAlignment = Alignment.End) {
        Text(
            "This is how your messages look.",
            color = colors.text,
            modifier = Modifier
                .widthIn(max = 280.dp)
                .background(colors.fill, RoundedCornerShape(18.dp))
                .padding(horizontal = 12.dp, vertical = 8.dp),
        )
        if (BubbleTextPalette.isHardToRead(textHex, bubbleHex)) {
            Text(
                "This may be hard to read on your bubble color.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
    }
}
