package com.ktw.circumvent.data

import com.ktw.circumvent.util.UnreadSpan
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

/**
 * Counts the messages in each of the latest [spans], with one listener per span, until cancelled.
 * A listener costs a read per unread message, so [spans] should only have what is on screen.
 */
suspend fun followUnreadCounts(
    spans: Flow<Set<UnreadSpan>>,
    observe: (UnreadSpan) -> Flow<Reading<Int>>,
    onChange: (UnreadSpan, Int) -> Unit,
) = coroutineScope {
    val jobs = mutableMapOf<UnreadSpan, Job>()
    spans.collect { wanted ->
        (jobs.keys - wanted).forEach { jobs.remove(it)?.cancel() }
        for (span in wanted - jobs.keys) {
            jobs[span] = launch {
                observe(span).keepListening().distinctUntilChanged().collect { onChange(span, it) }
            }
        }
    }
}
