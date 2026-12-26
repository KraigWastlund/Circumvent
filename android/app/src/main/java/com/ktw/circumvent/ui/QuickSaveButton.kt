package com.ktw.circumvent.ui

import androidx.compose.animation.Crossfade
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.SaveAlt
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.util.ExportedMedia
import com.ktw.circumvent.util.MediaViewerTarget

/** Where the save button goes. */
internal enum class SaveButtonPlacement {
    /** Left of the user's own bubbles. */
    BEFORE,

    /** Right of everything else. */
    AFTER,

    /** On the picture's top corner, where nothing fits beside it. */
    ON_TOP,
}

/** [content] is the message's attachment; it gets a save button if it is a photo or video. */
@Composable
internal fun WithSaveButton(message: Message, placement: SaveButtonPlacement, content: @Composable () -> Unit) {
    val target = MediaViewerTarget.of(message)
    when {
        target == null -> content()
        placement == SaveButtonPlacement.ON_TOP -> Box {
            content()
            QuickSaveButton(target, Modifier.align(Alignment.TopEnd).padding(8.dp))
        }
        else -> Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (placement == SaveButtonPlacement.BEFORE) QuickSaveButton(target)
            // Gives way to the button on narrow screens.
            Box(Modifier.weight(1f, fill = false)) { content() }
            if (placement == SaveButtonPlacement.AFTER) QuickSaveButton(target)
        }
    }
}

@Composable
private fun QuickSaveButton(target: MediaViewerTarget, modifier: Modifier = Modifier) {
    val saver = MediaQuickSaver.shared(LocalContext.current)
    val phases by saver.phases.collectAsStateWithLifecycle()
    val phase = phases[target.path]
    val save = rememberGallerySave(onDenied = saver::onSavingNotAllowed) { saver.save(target) }
    val kind = ExportedMedia.of(target).kind
    val label = when (phase) {
        null -> "Save ${kind.noun}"
        MediaQuickSaver.Phase.SAVING -> "Saving ${kind.noun}"
        MediaQuickSaver.Phase.SAVED -> "${kind.previewText} saved"
    }
    val ink = MaterialTheme.colorScheme.onSurfaceVariant
    Box(
        contentAlignment = Alignment.Center,
        // Compose takes touches up to 48 dp wide for it.
        modifier = modifier
            .size(32.dp)
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .clickable(enabled = phase == null, role = Role.Button, onClick = save)
            .semantics {
                contentDescription = label
                if (phase != null) liveRegion = LiveRegionMode.Polite
            },
    ) {
        Crossfade(phase, label = "save") { shown ->
            Box(Modifier.size(18.dp), contentAlignment = Alignment.Center) {
                when (shown) {
                    null -> Icon(Icons.Outlined.SaveAlt, contentDescription = null, tint = ink)
                    MediaQuickSaver.Phase.SAVING ->
                        CircularProgressIndicator(Modifier.size(16.dp), color = ink, strokeWidth = 2.dp)
                    MediaQuickSaver.Phase.SAVED -> Icon(Icons.Filled.Check, contentDescription = null, tint = ink)
                }
            }
        }
    }
}
