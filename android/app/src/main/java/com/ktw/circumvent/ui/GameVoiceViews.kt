package com.ktw.circumvent.ui

import android.Manifest
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconToggleButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.PublicProfile

/** What someone can do about the voice chat. */
internal class VoiceActions(
    val onTurnOn: () -> Unit = {},
    val onTurnOff: () -> Unit = {},
    val onMute: (Boolean) -> Unit = {},
)

/**
 * Runs the voice chat of a game while its screen shows, for someone who turned it on once. The first
 * time also asks for the microphone; without it the game goes on as before.
 *
 * @param mayTalk This person has a place in the game.
 */
@Composable
internal fun rememberVoiceActions(voice: GameVoice, mayTalk: Boolean): VoiceActions {
    val context = LocalContext.current
    val activity = LocalActivity.current
    var isDenied by rememberSaveable { mutableStateOf(false) }
    val question = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { isAllowed ->
        // Once it was refused for good, Android answers no by itself.
        if (isAllowed) voice.turnOn() else isDenied = true
    }
    if (isDenied) {
        AccessDialog(
            title = "Microphone Access Needed",
            text = "To talk with the others, allow Yak Yak to use the microphone. In Settings, tap Permissions, then Microphone. " +
                "You can also play without voice chat.",
            onClose = { isDenied = false },
        )
    }
    LifecycleStartEffect(voice, mayTalk) {
        if (mayTalk && voice.isWanted && context.isAllowed(Manifest.permission.RECORD_AUDIO)) voice.start()
        // Turning the phone also closes and opens the screen, but people talk on.
        onStopOrDispose { if (activity?.isChangingConfigurations != true) voice.leave() }
    }
    return VoiceActions(
        onTurnOn = {
            if (context.isAllowed(Manifest.permission.RECORD_AUDIO)) voice.turnOn() else question.launch(Manifest.permission.RECORD_AUDIO)
        },
        onTurnOff = voice::turnOff,
        onMute = voice::mute,
    )
}

/** In the title bar for the whole game. Turns the voice chat on first, then mutes and unmutes. */
@Composable
internal fun MuteToggle(state: GameVoiceState, actions: VoiceActions) {
    if (!state.isOn) {
        IconButton(onClick = actions.onTurnOn) { Icon(Icons.Outlined.Mic, contentDescription = TURN_ON) }
        return
    }
    IconToggleButton(checked = state.isMuted, onCheckedChange = actions.onMute) {
        Icon(
            if (state.isMuted) Icons.Filled.MicOff else Icons.Filled.Mic,
            contentDescription = if (state.isMuted) "Unmute" else "Mute",
            tint = if (state.isMuted) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
        )
    }
}

private const val TURN_ON = "Turn on voice chat"

/** Below the title bar: whether the microphones are open, and who is there and speaking. */
@Composable
internal fun VoiceStrip(state: GameVoiceState, actions: VoiceActions, uid: String, profile: (String) -> PublicProfile?) = Row(
    Modifier.widthIn(max = GamePageWidth).fillMaxWidth().heightIn(min = 48.dp).padding(start = 16.dp, end = 4.dp),
    horizontalArrangement = Arrangement.spacedBy(8.dp),
    verticalAlignment = Alignment.CenterVertically,
) {
    val status = state.status
    if (status == null) {
        state.problem?.let {
            Text(
                it,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.error,
                modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        TextButton(onClick = actions.onTurnOn) {
            Icon(Icons.Outlined.Mic, contentDescription = null)
            Text(TURN_ON, Modifier.padding(start = 8.dp))
        }
        return@Row
    }
    Icon(
        if (state.isMicrophoneOpen) Icons.Filled.Mic else Icons.Filled.MicOff,
        contentDescription = null,
        tint = if (state.isMicrophoneOpen) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.size(20.dp),
    )
    Text(
        status,
        style = MaterialTheme.typography.labelLarge,
        color = if (state.isMicrophoneOpen) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = 2,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
    )
    // Nobody can speak while someone draws, and the text needs the room.
    if (!state.isDrawing) {
        Row { state.people.forEach { SpeakerAvatar(it, isSelf = it.uid == uid, profile(it.uid)) } }
    }
    IconButton(onClick = actions.onTurnOff) { Icon(Icons.Filled.Close, contentDescription = "Turn off voice chat") }
}

/** With a ring while they speak, and faint until this phone hears them. */
@Composable
private fun SpeakerAvatar(person: VoicePerson, isSelf: Boolean, profile: PublicProfile?) {
    val name = if (isSelf) "You" else GameTexts.name(profile?.displayName)
    val what = when {
        !person.isConnected -> "connecting"
        person.isMuted -> "muted"
        person.isSpeaking -> "speaking"
        else -> "in the voice chat"
    }
    Box(
        Modifier
            .clearAndSetSemantics { contentDescription = "$name, $what" }
            .border(2.dp, if (person.isSpeaking) MaterialTheme.colorScheme.primary else Color.Transparent, CircleShape)
            .padding(4.dp)
            .alpha(if (person.isConnected) 1f else 0.4f),
        contentAlignment = Alignment.BottomEnd,
    ) {
        AvatarCircle(profile?.displayName ?: name, profile?.avatarColor ?: AvatarPalette.colors.first(), AVATAR_SIZE, profile?.photoURL)
        if (person.isMuted) {
            Icon(
                Icons.Filled.MicOff,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.error,
                modifier = Modifier.size(14.dp).background(MaterialTheme.colorScheme.surface, CircleShape).padding(1.dp),
            )
        }
    }
}

/** Six fit beside the text on a small phone. */
private const val AVATAR_SIZE = 24
