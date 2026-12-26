package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.keyframes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.WordBomb
import com.ktw.circumvent.ui.WordBombContent.Role

/** A game of Word Bomb, opened from its card. Having it open is what puts someone in the circle. */
@Composable
internal fun WordBombScreen(
    play: WordBombPlay,
    uid: String,
    profile: (String) -> PublicProfile?,
    /** The starter deleted the card, which closes the game for everyone. */
    isCardDeleted: Boolean,
    playAgain: PlayAgain?,
    onClose: () -> Unit,
) {
    BackHandler(onBack = onClose)
    LifecycleStartEffect(play) {
        play.setHere(true)
        onStopOrDispose { play.setHere(false) }
    }
    val followed by play.followed.collectAsStateWithLifecycle()
    val sounds = rememberGameSounds()
    if (!isCardDeleted) LiveSounds(sounds, play) { wordBombSounds(play, sounds::play) }
    WordBombPage(
        content = if (isCardDeleted) {
            WordBombContent.Message(Reason.DELETED.text)
        } else {
            WordBombContent.of(play.session, followed, uid) { profile(it)?.displayName }
        },
        profile = profile,
        now = play::now,
        onClose = onClose,
        onStart = play::start,
        onType = play::type,
        onSend = play::send,
        actions = { SoundToggle(sounds.isOn, sounds::turn) },
        playAgain = playAgain,
    )
}

/** Every state of the game's screen, from plain values. */
@Composable
internal fun WordBombPage(
    content: WordBombContent,
    profile: (String) -> PublicProfile? = { null },
    now: () -> Long = { 0 },
    onClose: () -> Unit = {},
    onStart: () -> Unit = {},
    onType: (String) -> Unit = {},
    onSend: () -> Unit = {},
    actions: @Composable () -> Unit = {},
    playAgain: PlayAgain? = null,
) = GameScaffold(WordBomb.NAME, onClose, actions) {
    when (content) {
        WordBombContent.Loading -> LoadingMessage("Loading…")
        is WordBombContent.Message -> CenteredMessage(content.text, "")
        is WordBombContent.Waiting -> WaitingPage(content, profile, onStart)
        is WordBombContent.Round -> RoundPage(content, profile, now, onType, onSend)
        is WordBombContent.Ended -> GamePage(playAgainFooter(playAgain)) {
            Text(content.status, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
            Scores(content.scores)
        }
    }
    // Over both a round and what comes after it, because the last bang ends the round.
    content.moment?.let { Bang(it, 200.dp) }
    if (content is WordBombContent.Round) Buzz(content)
}

/** The phone buzzes when the bomb arrives. The screen stays on for the whole round. */
@Composable
private fun Buzz(round: WordBombContent.Round) {
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(round.moment) {
        if (round.role == Role.HAS_BOMB) haptics.performHapticFeedback(HapticFeedbackType.LongPress)
    }
    val view = LocalView.current
    DisposableEffect(view) {
        view.keepScreenOn = true
        onDispose { view.keepScreenOn = false }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun WaitingPage(waiting: WordBombContent.Waiting, profile: (String) -> PublicProfile?, onStart: () -> Unit) = GamePage(
    footer = {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            (waiting.problem ?: waiting.hint)?.let {
                Text(
                    it,
                    color = if (waiting.problem != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
            Button(onStart, Modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = waiting.canStart) {
                Text(if (waiting.isStarting) "Starting…" else waiting.action)
            }
        }
    },
) {
    waiting.headline?.let {
        Text(
            it,
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier.semantics {
                heading()
                liveRegion = LiveRegionMode.Polite
            },
        )
    }
    if (waiting.isFirst) {
        Text("A bomb goes around with a few letters on it. When you have it, type a word with those letters in it before the fuse burns down.")
        Text(
            "Every word can be used once a round, the fuse gets shorter, and the letters get harder. You have ${WordBomb.LIVES} " +
                "lives. The last one left wins the round.",
        )
        Text("Up to ${ChatGame.MAX_PLAYERS} people can play. Whoever comes later watches and is in the next round.")
    }
    Text("In the next round", style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
    if (waiting.players.isEmpty()) Text("Nobody yet", color = MaterialTheme.colorScheme.onSurfaceVariant)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        waiting.players.forEach { player ->
            Column(
                Modifier.widthIn(min = 64.dp, max = 88.dp).clearAndSetSemantics { contentDescription = player.name },
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                val known = profile(player.uid)
                AvatarCircle(known?.displayName ?: player.name, known?.avatarColor ?: AvatarPalette.colors.first(), 52, known?.photoURL)
                Text(player.name, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
    Scores(waiting.scores)
}

@Composable
private fun Scores(scores: List<WordBombScore>) {
    if (scores.isEmpty()) return
    Text("Rounds won", style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
    Box(
        Modifier
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(14.dp))
            .padding(14.dp),
    ) { PlayerScoreList(scores, MaterialTheme.colorScheme.onSurface) }
}

@Composable
private fun RoundPage(
    round: WordBombContent.Round,
    profile: (String) -> PublicProfile?,
    now: () -> Long,
    onType: (String) -> Unit,
    onSend: () -> Unit,
) {
    val modifier = Modifier.fillMaxSize().imePadding().padding(horizontal = 16.dp, vertical = 4.dp)
    // By the screen, not by the room there is: moving the text field when the keyboard opens would close it.
    if (LocalConfiguration.current.screenHeightDp < 480) {
        Row(modifier, horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
            BombCircle(round, profile, now, Modifier.weight(1f).fillMaxHeight())
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                // There is no room for a line below the text field.
                Headline(round, round.problem ?: round.event)
                TakingPart(round, onType, onSend, hasProblemBelow = false)
            }
        }
    } else {
        Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Headline(round, round.event)
            BombCircle(round, profile, now, Modifier.weight(1f).fillMaxWidth())
            TakingPart(round, onType, onSend, hasProblemBelow = true)
        }
    }
}

/** Who has the bomb, and [detail]: what just happened. */
@Composable
private fun Headline(round: WordBombContent.Round, detail: String?) = Column(
    Modifier.fillMaxWidth().semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Assertive },
    horizontalAlignment = Alignment.CenterHorizontally,
) {
    Text(
        round.headline,
        style = MaterialTheme.typography.titleLarge,
        fontWeight = FontWeight.Bold,
        color = if (round.role == Role.HAS_BOMB) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface,
        textAlign = TextAlign.Center,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )
    Text(
        detail ?: "Round ${round.number}",
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )
}

@Composable
private fun TakingPart(round: WordBombContent.Round, onType: (String) -> Unit, onSend: () -> Unit, hasProblemBelow: Boolean) {
    round.hint?.let {
        Text(it, Modifier.padding(vertical = 12.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
    }
    if (round.role != Role.WATCHING) WordField(round, onType, onSend, hasProblemBelow)
}

/** There for the whole round, so the keyboard stays up while the bomb is elsewhere. */
@Composable
private fun WordField(round: WordBombContent.Round, onType: (String) -> Unit, onSend: () -> Unit, hasProblemBelow: Boolean) {
    val hasBomb = round.role == Role.HAS_BOMB
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    val shift = remember { Animatable(0f) }
    LaunchedEffect(round.refusals) {
        if (round.problem == null) return@LaunchedEffect
        shift.animateTo(0f, keyframes {
            durationMillis = 320
            -10f at 50
            10f at 120
            -6f at 190
            6f at 250
        })
    }
    OutlinedTextField(
        value = round.typed,
        onValueChange = onType,
        modifier = Modifier
            .widthIn(max = 480.dp)
            .fillMaxWidth()
            .graphicsLayer { translationX = shift.value * density }
            .focusRequester(focus),
        placeholder = { Text(if (hasBomb) "Word with ${WordBombTexts.capitals(round.turn.combo)}" else "Wait for the bomb…") },
        supportingText = if (hasProblemBelow) {
            { Text(round.problem.orEmpty(), modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
        } else {
            null
        },
        isError = round.problem != null,
        singleLine = true,
        trailingIcon = {
            IconButton(onSend, enabled = hasBomb && !round.isSending && round.typed.isNotBlank()) {
                Icon(Icons.AutoMirrored.Filled.Send, contentDescription = "Send word")
            }
        },
        keyboardOptions = KeyboardOptions(
            capitalization = KeyboardCapitalization.Characters,
            autoCorrectEnabled = false,
            keyboardType = KeyboardType.Ascii,
            imeAction = ImeAction.Send,
        ),
        // Without the default action, which would close the keyboard.
        keyboardActions = KeyboardActions(onSend = { onSend() }),
    )
}
