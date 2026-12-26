package com.ktw.circumvent.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.PublicProfile
import kotlinx.coroutines.delay

/** Someone waiting for a live game to begin. */
data class LobbyPerson(val uid: String, val name: String)

/**
 * The lobby of a live game: everyone who has it open waits until the host starts it. The host is
 * whoever started the game, or the next one while that person is away; the server says who.
 */
object GameLobby {
    /** How often the app says that someone is still there; the server forgets them after 40 seconds. */
    const val SEEN_MS = 15_000L
    const val MIN_PLAYERS = 2
    const val PLAY = "Play"

    fun people(uids: List<String>, own: String, name: (String) -> String?): List<LobbyPerson> =
        uids.map { LobbyPerson(it, if (it == own) "You" else GameTexts.name(name(it))) }

    /** What everyone waits for. */
    fun hint(host: String, own: String, count: Int, name: (String) -> String?): String = when {
        host != own -> "Waiting for ${GameTexts.name(name(host))} to start…"
        count < MIN_PLAYERS -> "Waiting for someone else to open the game…"
        else -> "Tap Play when everyone is here."
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun LobbyPeople(people: List<LobbyPerson>, profile: (String) -> PublicProfile?) = FlowRow(
    horizontalArrangement = Arrangement.spacedBy(12.dp),
    verticalArrangement = Arrangement.spacedBy(12.dp),
) {
    people.forEach { person ->
        Column(
            Modifier.widthIn(min = 64.dp, max = 88.dp).clearAndSetSemantics { contentDescription = person.name },
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            val known = profile(person.uid)
            AvatarCircle(known?.displayName ?: person.name, known?.avatarColor ?: AvatarPalette.colors.first(), 52, known?.photoURL)
            Text(person.name, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** @param action The button; null for those who wait for the host. */
@Composable
internal fun LobbyFooter(problem: String?, hint: String?, action: String?, canStart: Boolean, isStarting: Boolean, onStart: () -> Unit) =
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        (problem ?: hint)?.let {
            Text(
                it,
                color = if (problem != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        action?.let {
            Button(onStart, Modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = canStart) {
                Text(if (isStarting) "Starting…" else it)
            }
        }
    }

/**
 * Whether the screen should stay on, because a phone that turns it off leaves the lobby. Not
 * forever after the last person came or left: nobody may be looking.
 */
@Composable
internal fun isLobbyAwake(people: List<LobbyPerson>): Boolean {
    val isAwake by produceState(true, people) {
        value = true
        delay(AWAKE_MS)
        value = false
    }
    return isAwake && people.isNotEmpty()
}

@Composable
internal fun KeepScreenOn(isOn: Boolean) {
    val view = LocalView.current
    DisposableEffect(view, isOn) {
        view.keepScreenOn = isOn
        onDispose { view.keepScreenOn = false }
    }
}

private const val AWAKE_MS = 10 * 60_000L
