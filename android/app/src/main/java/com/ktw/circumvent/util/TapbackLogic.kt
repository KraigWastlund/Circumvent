package com.ktw.circumvent.util

import com.ktw.circumvent.model.Tapback

data class TapbackAggregate(
    val tapback: Tapback,
    val count: Int,
    val includesCurrentUser: Boolean,
    val userIds: List<String>,
)

object TapbackLogic {
    fun toggled(current: Tapback?, tapped: Tapback): Tapback? =
        if (current == tapped) null else tapped

    fun applying(reactions: Map<String, Tapback>, userId: String, tapped: Tapback): Map<String, Tapback> {
        val next = toggled(reactions[userId], tapped)
        return if (next == null) reactions - userId else reactions + (userId to next)
    }

    fun aggregates(reactions: Map<String, Tapback>, currentUid: String): List<TapbackAggregate> =
        // The menu's reactions first, in its order; then the others in a fixed order.
        (Tapback.quickPicks + (reactions.values.toSet() - Tapback.quickPicks.toSet()).sortedBy { it.wireValue }).mapNotNull { tapback ->
            val userIds = reactions.filterValues { it == tapback }.keys.sorted()
            if (userIds.isEmpty()) {
                null
            } else {
                TapbackAggregate(
                    tapback = tapback,
                    count = userIds.size,
                    includesCurrentUser = currentUid in userIds,
                    userIds = userIds,
                )
            }
        }

    /**
     * The reactions this person uses most, most used first; the defaults fill the other spots.
     * Equal counts keep the order of the defaults. Keep the same as on iPhone.
     */
    fun quickPicks(counts: Map<Tapback, Int>): List<Tapback> {
        val defaults = Tapback.quickPicks
        val used = counts.filterValues { it > 0 }.entries.sortedWith(
            compareByDescending<Map.Entry<Tapback, Int>> { it.value }
                .thenBy { entry -> defaults.indexOf(entry.key).takeIf { it >= 0 } ?: defaults.size }
                .thenBy { it.key.wireValue },
        ).map { it.key }
        return (used + defaults).distinct().take(defaults.size)
    }

    /**
     * What the long-press menu offers. The user's own reaction is always there, so tapping it
     * again can remove it.
     */
    fun menuChoices(current: Tapback?, counts: Map<Tapback, Int>): List<Tapback> {
        val picks = quickPicks(counts)
        return if (current == null || current in picks) picks else picks + current
    }

    fun inspectorText(userIds: List<String>, names: Map<String, String>): String {
        val labels = userIds.mapNotNull { names[it]?.trim()?.takeIf(String::isNotEmpty) }
        return if (labels.isEmpty()) "Reactions" else labels.joinToString(", ")
    }
}
