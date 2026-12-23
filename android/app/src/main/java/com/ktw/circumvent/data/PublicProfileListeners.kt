package com.ktw.circumvent.data

import com.ktw.circumvent.model.PublicProfile
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch

/**
 * Follows people's names, colors and photos, with one listener per person until [stop].
 * Someone who leaves a group is still followed, because their messages stay.
 */
class PublicProfileListeners(
    private val scope: CoroutineScope,
    private val observe: (String) -> Flow<Reading<PublicProfile?>>,
    private val onChange: (String, PublicProfile) -> Unit,
) {
    private val jobs = mutableMapOf<String, Job>()

    /** Starts following whoever in [uids] isn't followed yet. */
    fun follow(uids: Set<String>) {
        for (uid in uids) {
            if (uid.isBlank() || uid in jobs) continue
            jobs[uid] = scope.launch {
                // A profile that is gone keeps what was last known.
                observe(uid).keepListening().collect { profile -> if (profile != null) onChange(uid, profile) }
            }
        }
    }

    fun stop() {
        jobs.values.forEach { it.cancel() }
        jobs.clear()
    }
}
