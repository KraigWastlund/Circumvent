package com.ktw.circumvent.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * What the others guess and type, for the person who draws. As high when it is empty: the canvas
 * must not change its size under the finger.
 */
@Composable
internal fun GuessPills(pills: List<GuessPill>) {
    val list = rememberLazyListState()
    // The newest are in front, and the list would stay with the one it showed first.
    val first = pills.firstOrNull()?.key
    LaunchedEffect(first) { if (first != null) list.scrollToItem(0) }
    // Large text needs more room.
    val height = with(LocalDensity.current) {
        (MaterialTheme.typography.labelMedium.lineHeight.toDp() + MaterialTheme.typography.titleLarge.lineHeight.toDp()) + 12.dp
    }
    LazyRow(
        Modifier.fillMaxWidth().height(height),
        state = list,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items(pills, key = { it.key }) { Pill(it, Modifier.animateItem()) }
    }
}

private val Wrong = Color(0xFFFFB300)
private val Right = Color(0xFF2E7D32)
private val PillShape = RoundedCornerShape(16.dp)

@Composable
private fun Pill(pill: GuessPill, modifier: Modifier) {
    val isTyping = pill.state == GuessPill.State.TYPING
    val fill by animateColorAsState(
        when (pill.state) {
            GuessPill.State.TYPING -> MaterialTheme.colorScheme.surfaceContainer
            GuessPill.State.WRONG -> Wrong
            GuessPill.State.RIGHT -> Right
        },
        label = "guess",
    )
    val ink = when (pill.state) {
        GuessPill.State.TYPING -> MaterialTheme.colorScheme.onSurfaceVariant
        GuessPill.State.WRONG -> Color.Black
        GuessPill.State.RIGHT -> Color.White
    }
    Row(
        modifier
            .widthIn(max = 280.dp)
            .background(fill, PillShape)
            .border(1.5.dp, if (isTyping) MaterialTheme.colorScheme.outline else Color.Transparent, PillShape)
            .padding(horizontal = 12.dp, vertical = 6.dp)
            .clearAndSetSemantics {
                contentDescription = pill.spoken
                // Every letter read aloud would drown out everything else.
                if (!isTyping) liveRegion = LiveRegionMode.Polite
            },
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            when (pill.state) {
                GuessPill.State.TYPING -> Icons.Filled.Edit
                GuessPill.State.WRONG -> Icons.Filled.Close
                GuessPill.State.RIGHT -> Icons.Filled.Check
            },
            contentDescription = null,
            tint = ink,
            modifier = Modifier.size(20.dp),
        )
        Column {
            Text(pill.name, color = ink, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                pill.text,
                color = ink,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = if (isTyping) FontWeight.Normal else FontWeight.Bold,
                fontStyle = if (isTyping) FontStyle.Italic else FontStyle.Normal,
                maxLines = 1,
                // While typing, the end is what changes.
                overflow = if (isTyping) TextOverflow.StartEllipsis else TextOverflow.Ellipsis,
            )
        }
    }
}
