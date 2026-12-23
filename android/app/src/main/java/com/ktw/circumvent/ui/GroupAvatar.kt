package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.util.ChatListRowLogic
import kotlin.math.roundToInt

/**
 * Overlapping circles for a group's members, arranged inside a [size] square. One person fills
 * the whole square.
 */
@Composable
fun GroupAvatar(
    cluster: ChatListRowLogic.Cluster,
    profileFor: (String) -> PublicProfile?,
    size: Int,
    modifier: Modifier = Modifier,
    /** What the avatar is on. */
    background: Color = MaterialTheme.colorScheme.background,
) {
    val count = cluster.memberIds.size + if (cluster.overflow > 0) 1 else 0
    val diameter = when (count) {
        0, 1 -> size
        2 -> (size * 0.6f).roundToInt()
        else -> (size * 0.54f).roundToInt()
    }
    // Direction from the center, from -1 to 1 on each axis.
    val spots = when (count) {
        0, 1 -> listOf(0f to 0f)
        2 -> listOf(-1f to -1f, 1f to 1f)
        3 -> listOf(0f to -1f, -1f to 0.8f, 1f to 0.8f)
        else -> listOf(-1f to -1f, 1f to -1f, -1f to 1f, 1f to 1f)
    }
    val reach = (size - diameter) / 2f

    Box(modifier.size(size.dp), contentAlignment = Alignment.Center) {
        spots.take(count).forEachIndexed { index, (x, y) ->
            // A thin ring separates each circle from the ones it overlaps.
            val ring = if (count > 1) {
                Modifier.size((diameter + 3).dp).background(background, CircleShape)
            } else {
                Modifier
            }
            Box(Modifier.offset((x * reach).dp, (y * reach).dp).then(ring), contentAlignment = Alignment.Center) {
                val uid = cluster.memberIds.getOrNull(index)
                if (uid == null) {
                    OverflowCircle(cluster.overflow, diameter)
                } else {
                    val profile = profileFor(uid)
                    AvatarCircle(
                        name = profile?.displayName.orEmpty(),
                        colorHex = profile?.avatarColor ?: AvatarPalette.colors.first(),
                        size = diameter,
                        photoURL = profile?.photoURL,
                    )
                }
            }
        }
    }
}

/** "+2" */
@Composable
private fun OverflowCircle(count: Int, size: Int) {
    Box(
        Modifier.size(size.dp).background(MaterialTheme.colorScheme.surfaceVariant, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        // Sized to the circle, whatever the phone's text size is.
        val fontSize = with(LocalDensity.current) { (size * if (count < 100) 0.4f else 0.3f).dp.toSp() }
        Text(
            "+$count",
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            fontSize = fontSize,
            lineHeight = fontSize,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}
