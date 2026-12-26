package com.ktw.circumvent.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.VolumeOff
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material3.Icon
import androidx.compose.material3.IconToggleButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.ktw.circumvent.data.GameSounds
import com.ktw.circumvent.model.BombEvent
import com.ktw.circumvent.model.BombState
import com.ktw.circumvent.model.BombTurn
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.DrawLive
import com.ktw.circumvent.model.QuickDraw
import com.ktw.circumvent.model.WordBomb
import com.ktw.circumvent.util.GameSound
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/** The sounds of a live game, for as long as its screen is there. */
@Composable
internal fun rememberGameSounds(): GameSounds {
    val context = LocalContext.current
    val sounds = remember { GameSounds.of(context) }
    DisposableEffect(sounds) { onDispose { sounds.release() } }
    return sounds
}

/** Runs [follow] while the screen shows, so a game in the background is silent. */
@Composable
internal fun LiveSounds(sounds: GameSounds, play: OpenGame, follow: suspend () -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, sounds, play) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { follow() }
    }
}

/** In the title bar of a live game. */
@Composable
internal fun SoundToggle(isOn: Boolean, onChange: (Boolean) -> Unit) = IconToggleButton(isOn, onChange) {
    Icon(
        if (isOn) Icons.AutoMirrored.Outlined.VolumeUp else Icons.AutoMirrored.Outlined.VolumeOff,
        contentDescription = "Game sounds",
    )
}

/** When to play what. */
internal object LiveGameSounds {
    /** How long a bang is heard before the winner's fanfare. */
    const val AFTER_BOOM_MS = 800L

    /** Quick Draw counts down this many seconds. */
    const val LAST_SECONDS = 5

    /** What someone hears when a game of Word Bomb goes from [before] to [after]. */
    fun ofBomb(before: BombState?, after: BombState?): List<GameSound> {
        // Someone who has just opened the game doesn't hear what happened earlier.
        if (before == null || after == null || after.turn == before.turn) return emptyList()
        val event = when (after.last) {
            is BombEvent.Boom -> GameSound.BOOM
            is BombEvent.Found -> GameSound.PASS
            null -> GameSound.ROUND_START.takeIf { after.round != before.round }
        }
        return listOfNotNull(event, GameSound.WIN.takeIf { after.now == null && after.winner != null })
    }

    /** From one tick of the fuse to the next, faster and faster. */
    fun tickEvery(msLeft: Long): Long = (110 + msLeft / 9).coerceAtMost(1_000)

    fun tick(turn: BombTurn, msLeft: Long): GameSound =
        if (msLeft < (turn.endsAt - turn.startsAt) * WordBomb.HURRY_SHARE) GameSound.HURRY_TICK else GameSound.TICK

    /** What someone hears when a game of Quick Draw goes from [before] to [after]. */
    fun ofDrawing(before: ChatGame?, after: ChatGame?): GameSound? {
        val was = before?.live ?: return null
        val live = after?.live ?: return null
        return when {
            before.isFinished -> null
            after.isFinished -> GameSound.WIN.takeIf { QuickDraw.winners(after.playedIds, live.scores).isNotEmpty() }
            was.phase == live.phase && was.round == live.round -> null
            live.phase == DrawLive.Phase.DRAWING -> GameSound.ROUND_START
            live.phase == DrawLive.Phase.REVEAL -> GameSound.CORRECT.takeIf { live.winnerId != null }
            else -> null
        }
    }
}

/** Until it is cancelled. */
internal suspend fun wordBombSounds(play: WordBombPlay, sound: (GameSound) -> Unit) = coroutineScope {
    val bombs = play.followed.map { followed -> followed.game?.takeIf { !it.isFinished }?.bomb }.distinctUntilChanged()
    launch {
        var before: BombState? = null
        bombs.collect { bomb ->
            val sounds = LiveGameSounds.ofBomb(before, bomb)
            before = bomb
            sounds.forEachIndexed { index, next ->
                // On its own, so nothing that happens meanwhile is late.
                if (index == 0) sound(next) else soundLater(next, sound)
            }
        }
    }
    launch {
        bombs.map { it?.now }.distinctUntilChanged().collectLatest { turn -> if (turn != null) burn(turn, play::now, sound) }
    }
    launch { snapshotFlow { play.session.refusals }.drop(1).collect { sound(GameSound.REJECT) } }
}

private fun CoroutineScope.soundLater(next: GameSound, sound: (GameSound) -> Unit) = launch {
    delay(LiveGameSounds.AFTER_BOOM_MS)
    sound(next)
}

/** Ticks from when the fuse is lit until it has burned down. Then it is quiet until the bang. */
private suspend fun burn(turn: BombTurn, now: () -> Long, sound: (GameSound) -> Unit) {
    while (true) {
        val time = now()
        if (time >= turn.endsAt) return
        if (time < turn.startsAt) {
            delay(turn.startsAt - time)
            continue
        }
        val left = turn.endsAt - time
        sound(LiveGameSounds.tick(turn, left))
        delay(LiveGameSounds.tickEvery(left))
    }
}

/** Until it is cancelled. */
internal suspend fun quickDrawSounds(play: QuickDrawPlay, sound: (GameSound) -> Unit) = coroutineScope {
    launch {
        var before: ChatGame? = null
        play.followed.map { it.game }.distinctUntilChanged().collect { game ->
            LiveGameSounds.ofDrawing(before, game)?.let(sound)
            before = game
        }
    }
    launch {
        snapshotFlow { play.session.secondsLeft }.drop(1).collect { seconds ->
            val isDrawing = play.followed.value.game?.let { !it.isFinished && it.live?.phase == DrawLive.Phase.DRAWING } == true
            if (isDrawing && seconds in 1..LiveGameSounds.LAST_SECONDS) sound(GameSound.TICK)
        }
    }
}
