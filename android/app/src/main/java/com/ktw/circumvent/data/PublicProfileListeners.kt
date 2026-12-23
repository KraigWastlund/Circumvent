package com.ktw.circumvent.data

import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.util.AccountDeletion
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
                observe(uid).keepListening().collect { profile ->
                    // The server says it's gone: the account was deleted.
                    onChange(uid, profile ?: AccountDeletion.deletedProfile(uid))
                }
            }
        }
    }

    fun stop() {
        jobs.values.forEach { it.cancel() }
        jobs.clear()
    }
}
