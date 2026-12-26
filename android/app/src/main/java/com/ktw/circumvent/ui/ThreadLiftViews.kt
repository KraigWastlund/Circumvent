package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyListLayoutInfo
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.util.ThreadLift
import kotlin.coroutines.coroutineContext

/** Passes what the list has no use for on to [lift]. Flings carry on in it as well. */
internal class ThreadLiftConnection(private val lift: ThreadLift) : NestedScrollConnection {
    override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset =
        Offset(0f, lift.beforeScroll(available.y))

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
        Offset(0f, lift.afterScroll(consumed.y, available.y))
}

/** The space below the newest message. The list reads it when measuring, without recomposing. */
internal class ThreadLiftPadding(private val lift: ThreadLift, private val density: Density) : PaddingValues {
    override fun calculateLeftPadding(layoutDirection: LayoutDirection): Dp = 0.dp
    override fun calculateTopPadding(): Dp = 0.dp
    override fun calculateRightPadding(layoutDirection: LayoutDirection): Dp = 0.dp
    override fun calculateBottomPadding(): Dp = with(density) { lift.spaceBelow.toDp() }
}

internal fun ThreadLift.measured(layout: LazyListLayoutInfo) {
    val height = layout.viewportEndOffset - layout.viewportStartOffset
    if (height <= 0) return
    val rows = layout.visibleItemsInfo
    val allRowsHeight = if (rows.isNotEmpty() && rows.size == layout.totalItemsCount) {
        (rows.maxOf { it.offset + it.size } - rows.minOf { it.offset }).toFloat()
    } else {
        null
    }
    measured(height.toFloat(), allRowsHeight)
}

/** Brings the messages back to their normal place. False when [isStopped] ended it before that. */
internal suspend fun ThreadLift.close(isStopped: () -> Boolean): Boolean {
    if (!isOpen) return true
    // Animations are turned off on the phone.
    if (coroutineContext[MotionDurationScale]?.scaleFactor == 0f) {
        closeNow()
        return true
    }
    var last = withFrameNanos { it }
    while (isOpen) {
        if (isStopped()) return false
        withFrameNanos { now ->
            if (!isStopped()) closeStep((now - last) / 1_000_000f)
            last = now
        }
    }
    return true
}
