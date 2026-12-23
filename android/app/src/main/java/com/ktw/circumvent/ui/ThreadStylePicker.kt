package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.ThreadStyle

/** Picks how the chat looks for everyone in it, in Chat info / Group info. */
@Composable
internal fun ThreadStylePicker(selection: ThreadStyle, onSelect: (ThreadStyle) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Column(Modifier.padding(bottom = 16.dp)) {
        Text("Thread style", style = MaterialTheme.typography.titleMedium)
        Text(
            "Changes how this chat looks for everyone in it.",
            style = MaterialTheme.typography.bodySmall,
            color = scheme.onSurfaceVariant,
        )
        Column(Modifier.selectableGroup().padding(top = 4.dp)) {
            ThreadStyle.entries.forEach { style ->
                Row(
                    Modifier
                        .fillMaxWidth()
                        // Tapping the checked row still shares a style nobody picked yet.
                        .selectable(style == selection, role = Role.RadioButton) { onSelect(style) }
                        .heightIn(min = 48.dp)
                        .padding(vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(style.title)
                        Text(style.summary, style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
                    }
                    if (style == selection) {
                        // The row itself says that it is selected.
                        Icon(Icons.Filled.Check, contentDescription = null, tint = scheme.primary)
                    }
                }
            }
        }
    }
}
