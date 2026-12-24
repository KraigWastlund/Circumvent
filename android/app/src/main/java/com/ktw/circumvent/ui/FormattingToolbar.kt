package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatAlignLeft
import androidx.compose.material.icons.automirrored.outlined.FormatAlignRight
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.BorderColor
import androidx.compose.material.icons.outlined.Celebration
import androidx.compose.material.icons.outlined.FormatAlignCenter
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatColorText
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.FormatListNumbered
import androidx.compose.material.icons.outlined.FormatSize
import androidx.compose.material.icons.outlined.FormatStrikethrough
import androidx.compose.material.icons.outlined.FormatUnderlined
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.util.FormatChange
import com.ktw.circumvent.util.LineFormat
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.TextFormat
import java.util.Locale

/** A button that opens a row of choices. Not a menu: that would close the keyboard. */
private enum class FormatChoices { HIGHLIGHT, COLOR, SIZE, EFFECT }

/** Every formatting tool, and undo. They work on the selection, or on what is typed next; effects on the whole message. */
@Composable
internal fun FormattingToolbar(editor: FormattedTextEditor, modifier: Modifier = Modifier) {
    var open by rememberSaveable { mutableStateOf<FormatChoices?>(null) }
    val toggleOpen = { choices: FormatChoices -> open = choices.takeIf { it != open } }

    Column(modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp)) {
        when (open) {
            FormatChoices.HIGHLIGHT -> HighlightChoices(editor)
            FormatChoices.COLOR -> ColorChoices(editor)
            FormatChoices.SIZE -> SizeChoices(editor)
            FormatChoices.EFFECT -> EffectChoices(editor)
            null -> Unit
        }
        BoxWithConstraints {
            if (maxWidth >= 640.dp) {
                // Leaves more room for the text when the phone is turned.
                ToolRow {
                    CharacterTools(editor, open, toggleOpen)
                    LineTools(editor, open, toggleOpen)
                    ChoicesTool(
                        "Effect", Icons.Outlined.Celebration, editor.effect?.label ?: "None",
                        isOn = editor.effect != null || open == FormatChoices.EFFECT,
                    ) { toggleOpen(FormatChoices.EFFECT) }
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    // Its own button when turned, which can stay open while this row is here.
                    if (open != FormatChoices.EFFECT) EffectChoices(editor)
                    ToolRow { CharacterTools(editor, open, toggleOpen) }
                    ToolRow { LineTools(editor, open, toggleOpen) }
                }
            }
        }
    }
}

@Composable
private fun ToolRow(tools: @Composable RowScope.() -> Unit) =
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(2.dp), content = tools)

@Composable
private fun RowScope.CharacterTools(
    editor: FormattedTextEditor,
    open: FormatChoices?,
    toggleOpen: (FormatChoices) -> Unit,
) {
    val format = editor.currentFormat
    ToggleTool("Bold", Icons.Outlined.FormatBold, format.bold, editor::toggleBold)
    ToggleTool("Italic", Icons.Outlined.FormatItalic, format.italic, editor::toggleItalic)
    ToggleTool("Underline", Icons.Outlined.FormatUnderlined, format.underline, editor::toggleUnderline)
    ToggleTool("Strikethrough", Icons.Outlined.FormatStrikethrough, format.strikethrough, editor::toggleStrikethrough)
    ChoicesTool(
        "Highlight", Icons.Outlined.BorderColor, format.highlight?.label ?: "None",
        isOn = format.highlight != null || open == FormatChoices.HIGHLIGHT,
    ) { toggleOpen(FormatChoices.HIGHLIGHT) }
    ChoicesTool(
        "Text color", Icons.Outlined.FormatColorText,
        format.color?.let { AvatarPalette.preset(it.hex)?.name ?: "Custom" } ?: "Normal",
        isOn = format.color != null || open == FormatChoices.COLOR,
    ) { toggleOpen(FormatChoices.COLOR) }
    ActionTool("Undo", Icons.AutoMirrored.Outlined.Undo, editor.canUndo, editor::undo)
}

@Composable
private fun RowScope.LineTools(
    editor: FormattedTextEditor,
    open: FormatChoices?,
    toggleOpen: (FormatChoices) -> Unit,
) {
    val size = editor.currentFormat.size
    val line = editor.currentLineFormat
    ChoicesTool(
        "Text size", Icons.Outlined.FormatSize, size.label,
        isOn = size != TextFormat.Size.NORMAL || open == FormatChoices.SIZE,
    ) { toggleOpen(FormatChoices.SIZE) }
    ToggleTool(
        "Bulleted list", Icons.AutoMirrored.Outlined.FormatListBulleted, line.list == LineFormat.ListKind.BULLET,
    ) { editor.toggleList(LineFormat.ListKind.BULLET) }
    ToggleTool(
        "Numbered list", Icons.Outlined.FormatListNumbered, line.list == LineFormat.ListKind.NUMBER,
    ) { editor.toggleList(LineFormat.ListKind.NUMBER) }
    AlignTool("Align left", Icons.AutoMirrored.Outlined.FormatAlignLeft, LineFormat.Alignment.LEFT, editor)
    AlignTool("Center", Icons.Outlined.FormatAlignCenter, LineFormat.Alignment.CENTER, editor)
    AlignTool("Align right", Icons.AutoMirrored.Outlined.FormatAlignRight, LineFormat.Alignment.RIGHT, editor)
    ActionTool("Redo", Icons.AutoMirrored.Outlined.Redo, editor.canRedo, editor::redo)
}

// Buttons

@Composable
private fun RowScope.ToggleTool(name: String, icon: ImageVector, isOn: Boolean, onToggle: () -> Unit) =
    ToolIcon(name, icon, isOn, Modifier.toggleable(isOn, role = Role.Checkbox) { onToggle() })

@Composable
private fun RowScope.AlignTool(
    name: String,
    icon: ImageVector,
    alignment: LineFormat.Alignment,
    editor: FormattedTextEditor,
) {
    val isOn = editor.currentLineFormat.alignment == alignment
    ToolIcon(name, icon, isOn, Modifier.selectable(isOn, role = Role.RadioButton) { editor.align(alignment) })
}

@Composable
private fun RowScope.ChoicesTool(name: String, icon: ImageVector, value: String, isOn: Boolean, onClick: () -> Unit) =
    ToolIcon(
        name, icon, isOn,
        Modifier
            .clickable(onClickLabel = "show or hide choices", role = Role.Button, onClick = onClick)
            .semantics { stateDescription = value },
    )

@Composable
private fun RowScope.ActionTool(name: String, icon: ImageVector, enabled: Boolean, onClick: () -> Unit) =
    ToolIcon(
        name, icon, isOn = false,
        Modifier
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .alpha(if (enabled) 1f else 0.38f),
    )

@Composable
private fun RowScope.ToolIcon(name: String, icon: ImageVector, isOn: Boolean, action: Modifier) {
    val scheme = MaterialTheme.colorScheme
    Box(
        Modifier
            .weight(1f)
            .height(48.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(if (isOn) scheme.secondaryContainer else scheme.surfaceVariant)
            .then(action),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = name, tint = if (isOn) scheme.onSecondaryContainer else scheme.onSurfaceVariant)
    }
}

// Choices

@Composable
private fun ChoicesRow(choices: @Composable RowScope.() -> Unit) = Row(
    Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).selectableGroup(),
    verticalAlignment = Alignment.CenterVertically,
    content = choices,
)

@Composable
private fun HighlightChoices(editor: FormattedTextEditor) = ChoicesRow {
    val current = editor.currentFormat.highlight
    TextFormat.Highlight.entries.forEach { highlight ->
        SwatchChoice(highlight.label, highlight.color.hex, highlight == current) {
            editor.format(FormatChange.highlight(highlight))
        }
    }
    TextButton(onClick = { editor.format(FormatChange.highlight(null)) }) { Text("No highlight") }
}

@Composable
private fun ColorChoices(editor: FormattedTextEditor) {
    var isPicking by rememberSaveable { mutableStateOf(false) }
    val current = editor.currentFormat.color
    ChoicesRow {
        TextButton(onClick = { editor.format(FormatChange.color(null)) }) { Text("Normal") }
        TextButton(onClick = { isPicking = true }) { Text("Any color") }
        AvatarPalette.presets.forEach { preset ->
            SwatchChoice(preset.name, preset.hex, preset.hex.equals(current?.hex, ignoreCase = true)) {
                editor.format(FormatChange.color(RgbColor.parse(preset.hex)))
            }
        }
    }
    if (isPicking) {
        val background = MaterialTheme.colorScheme.background
        ColorDialog(
            title = "Text color",
            initial = current ?: RgbColor.parse(AvatarPalette.colors.first())!!,
            preview = { hex ->
                val color = formattedTextColor(TextFormat(color = RgbColor.parse(hex)), background.toRgb())
                Text(
                    "Yak Yak",
                    Modifier
                        .background(background, RoundedCornerShape(8.dp))
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    color = color?.toColor() ?: MaterialTheme.colorScheme.onBackground,
                    fontWeight = FontWeight.Bold,
                    style = MaterialTheme.typography.headlineSmall,
                )
            },
            onDismiss = { isPicking = false },
            onDone = {
                isPicking = false
                editor.format(FormatChange.color(RgbColor.parse(it)))
            },
        )
    }
}

@Composable
private fun SizeChoices(editor: FormattedTextEditor) = ChoicesRow {
    val current = editor.currentFormat.size
    TextFormat.Size.entries.forEach { size ->
        val isOn = size == current
        Box(
            Modifier
                .height(48.dp)
                .clip(RoundedCornerShape(8.dp))
                .selectable(isOn, role = Role.RadioButton) { editor.format(FormatChange.size(size)) }
                .padding(horizontal = 16.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                size.label,
                color = if (isOn) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onBackground,
                fontWeight = if (isOn) FontWeight.Bold else null,
            )
        }
    }
}

@Composable
private fun EffectChoices(editor: FormattedTextEditor) = ChoicesRow {
    EffectChip(null, editor.effect == null) { editor.effect = null }
    MessageEffect.Group.entries.forEach { group ->
        Text(
            group.label,
            Modifier.padding(start = 12.dp, end = 4.dp),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        group.effects.forEach { effect ->
            val isOn = effect == editor.effect
            // Tapping the chosen one takes it off.
            EffectChip(effect, isOn) { editor.effect = effect.takeUnless { isOn } }
        }
    }
}

@Composable
private fun SwatchChoice(name: String, hex: String, isOn: Boolean, onClick: () -> Unit) = Box(
    Modifier
        .size(48.dp)
        .clip(CircleShape)
        .selectable(isOn, role = Role.RadioButton, onClick = onClick)
        .semantics { contentDescription = name },
    contentAlignment = Alignment.Center,
) {
    if (isOn) Box(Modifier.size(38.dp).border(2.dp, MaterialTheme.colorScheme.onSurface, CircleShape))
    Swatch(hex)
}

private val Enum<*>.label: String get() = name.lowercase(Locale.ROOT).replaceFirstChar(Char::uppercase)
