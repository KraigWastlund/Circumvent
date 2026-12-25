package com.ktw.circumvent.ui

import android.os.Build
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.imeNestedScroll
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp

/**
 * Swiping down on the list closes the keyboard, like on iPhone. The keyboard follows the finger on
 * Android 11 and later; older versions can only close it in one go. The list's own scrolling
 * (`animateScrollToItem`) isn't a nested scroll, so it never closes the keyboard.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Modifier.swipeDownClosesKeyboard(): Modifier {
    // Only while the keyboard is open: imeNestedScroll would also open it on a swipe up at the end
    // of the list.
    if (!WindowInsets.isImeVisible) return this
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) return imeNestedScroll()

    val keyboard = LocalSoftwareKeyboardController.current
    val threshold = with(LocalDensity.current) { 24.dp.toPx() }
    val connection = remember(keyboard, threshold) {
        SwipeDownConnection(threshold) { keyboard?.hide() }
    }
    return nestedScroll(connection)
}

/** Calls [onSwipeDown] once per swipe, when a finger has moved down by [threshold] pixels. */
internal class SwipeDownConnection(
    private val threshold: Float,
    private val onSwipeDown: () -> Unit,
) : NestedScrollConnection {
    private var distance = 0f
    private var reported = false

    override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
        // Flings and other movement without a finger don't count.
        if (source == NestedScrollSource.UserInput) {
            // Moving up starts the count again.
            distance = if (available.y < 0f) 0f else distance + available.y
            if (distance >= threshold && !reported) {
                reported = true
                onSwipeDown()
            }
        }
        // The list still scrolls.
        return Offset.Zero
    }

    /** The finger was lifted. */
    override suspend fun onPreFling(available: Velocity): Velocity {
        distance = 0f
        reported = false
        return Velocity.Zero
    }
}
