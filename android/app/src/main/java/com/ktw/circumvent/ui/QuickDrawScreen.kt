package com.ktw.circumvent.ui

import android.content.res.Configuration
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.model.DrawColor
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.QuickDraw
import com.ktw.circumvent.model.StrokePart

/** What someone can do in a round. */
internal class QuickDrawActions(
    /** Where on the canvas, from 0 to [QuickDraw.CANVAS_SIZE]. */
    val onPenDown: (Int, Int) -> Unit = { _, _ -> },
    val onPenMove: (Int, Int) -> Unit = { _, _ -> },
    val onPenUp: () -> Unit = {},
    val onColor: (DrawColor) -> Unit = {},
    val onUndo: () -> Unit = {},
    val onClear: () -> Unit = {},
    val onType: (String) -> Unit = {},
    val onGuess: () -> Unit = {},
)

/** A game of Quick Draw, opened from its card. Opening it is joining; closing it is leaving until the next time. */
@Composable
internal fun QuickDrawScreen(
    play: QuickDrawPlay,
    uid: String,
    profile: (String) -> PublicProfile?,
    /** The starter deleted the card, which closes the game for everyone. */
    isCardDeleted: Boolean,
    playAgain: PlayAgain?,
    onClose: () -> Unit,
) {
    BackHandler(onBack = onClose)
    LifecycleStartEffect(play) {
        play.resume()
        onStopOrDispose { play.pause() }
    }
    val followed by play.followed.collectAsStateWithLifecycle()
    val content = if (isCardDeleted) QuickDrawContent.deleted else QuickDrawContent.of(play.session, followed, uid) { profile(it)?.displayName }
    val sounds = rememberGameSounds()
    if (!isCardDeleted) LiveSounds(sounds, play) { quickDrawSounds(play, sounds::play) }
    val mayTalk = play.wasJoined && !isCardDeleted && play.session.refusal == null
    val voice = play.voice.takeIf { it.hasMicrophone }
    val voiceActions = voice?.let { rememberVoiceActions(it, mayTalk) }
    val voiceState = voice?.state?.takeIf { mayTalk }
    // Nobody touches the screen while watching, in the lobby, or while talking until someone else comes. At the
    // scores it turns off as usual, which also ends the voice chat of a phone left lying around.
    val isLobbyAwake = isLobbyAwake((content as? QuickDrawContent.Waiting)?.people.orEmpty())
    val isWaitingAwake = content is QuickDrawContent.Waiting && (isLobbyAwake || voiceState?.isOn == true)
    KeepScreenOn(content is QuickDrawContent.Round || isWaitingAwake)
    val isDrawing = content is QuickDrawContent.Round && content.role != QuickDrawContent.Role.REVEAL
    QuickDrawPage(
        content = content,
        onClose = onClose,
        actions = QuickDrawActions(
            play::penDown, play::penMove, play::penUp, play::choose, play::undo, play::clear, play::type, play::guess,
        ),
        titleActions = {
            if (voiceState != null && voiceActions != null) MuteToggle(voiceState, voiceActions)
            SoundToggle(sounds.isOn, sounds::turn)
        },
        voice = {
            // While someone draws, the drawing gets the room. The button in the title bar stays.
            val isRoomy = !isDrawing || (voiceState?.isOn == true && !isKeyboardUp() && !isShortLandscape())
            if (voiceState != null && voiceActions != null && isRoomy) VoiceStrip(voiceState, voiceActions, uid, profile)
        },
        playAgain = playAgain,
        profile = profile,
        onStart = play::start,
    )
}

/** Every state of the game's screen, from plain values. */
@Composable
internal fun QuickDrawPage(
    content: QuickDrawContent,
    onClose: () -> Unit = {},
    actions: QuickDrawActions = QuickDrawActions(),
    titleActions: @Composable () -> Unit = {},
    /** Above everything else, where there is room for it. */
    voice: @Composable () -> Unit = {},
    playAgain: PlayAgain? = null,
    profile: (String) -> PublicProfile? = { null },
    onStart: () -> Unit = {},
) = GameScaffold(QuickDraw.NAME, onClose, titleActions) {
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        voice()
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            when (content) {
                QuickDrawContent.Loading -> LoadingMessage("Joining…")
                is QuickDrawContent.Message -> CenteredMessage(content.text, "")
                is QuickDrawContent.Waiting -> WaitingPage(content, profile, onStart)
                is QuickDrawContent.Round -> RoundPage(content, actions)
                is QuickDrawContent.Results -> GamePage(playAgainFooter(playAgain)) {
                    Text(content.status, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
                    Scores(content.scores)
                }
            }
        }
    }
}

@Composable
private fun isKeyboardUp(): Boolean = WindowInsets.ime.getBottom(LocalDensity.current) > 0

/** On a phone. By the screen, not the room left: another layout when the keyboard opens would close it again. */
@Composable
private fun isShortLandscape(): Boolean =
    LocalConfiguration.current.let { it.orientation == Configuration.ORIENTATION_LANDSCAPE && it.screenHeightDp < 480 }

@Composable
private fun WaitingPage(waiting: QuickDrawContent.Waiting, profile: (String) -> PublicProfile?, onStart: () -> Unit) = GamePage(
    footer = waiting.hint?.let { hint ->
        {
            LobbyFooter(
                waiting.problem, hint, GameLobby.PLAY.takeIf { waiting.isHost }, waiting.canStart, waiting.isStarting, onStart,
            )
        }
    },
) {
    if (waiting.hint == null) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
            Text(
                if (waiting.round == null) "Waiting for someone to join" else "Waiting for someone to come back",
                style = MaterialTheme.typography.headlineSmall,
                modifier = Modifier.semantics { heading() },
            )
        }
        waiting.round?.let { Text("$it is over. The game goes on as soon as two people are here.") }
            ?: Text("The game starts as soon as someone else in the chat opens it.")
    }
    if (waiting.people.isNotEmpty()) {
        Text("Ready to play", style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
        LobbyPeople(waiting.people, profile)
    }
    Text(
        "One person gets a secret word and ${QuickDraw.DRAW_SECONDS} seconds to draw it. Everyone else watches and types guesses. " +
            "The first right guess wins the round.",
    )
    Text(
        "The faster the guess, the more points, for the one who draws too. Winning rounds in a row brings extra. " +
            "Then it's the next person's turn to draw.",
    )
    // Otherwise it is above the button.
    if (waiting.hint == null) waiting.problem?.let { Problem(it) }
    Scores(waiting.scores)
}

@Composable
private fun Scores(scores: List<QuickDrawScore>) {
    if (scores.isEmpty()) return
    Box(
        Modifier
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(14.dp))
            .padding(14.dp),
    ) { PlayerScoreList(scores, MaterialTheme.colorScheme.onSurface) }
}

@Composable
private fun Problem(text: String) = Text(
    text,
    color = MaterialTheme.colorScheme.error,
    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
)

@Composable
private fun RoundPage(round: QuickDrawContent.Round, actions: QuickDrawActions) =
    BoxWithConstraints(Modifier.fillMaxSize().imePadding(), contentAlignment = Alignment.TopCenter) {
        val spacing = Arrangement.spacedBy(8.dp)
        if (isShortLandscape()) {
            // In landscape on a phone, the rest is beside the canvas.
            Row(Modifier.fillMaxSize().padding(12.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                DrawingCanvas(round, actions, Modifier.fillMaxHeight().aspectRatio(1f, matchHeightConstraintsFirst = true))
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = spacing) {
                    Heading(round)
                    round.pills?.let { GuessPills(it) }
                    BelowCanvas(round, actions)
                }
            }
        } else {
            // With the keyboard up, the drawing matters more than what others guessed.
            val isTight = round.role == QuickDrawContent.Role.GUESSER && maxHeight < 480.dp
            Column(
                Modifier.widthIn(max = GamePageWidth).fillMaxSize().padding(12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = spacing,
            ) {
                Heading(round, isTight)
                // Above the canvas, where no hand is in the way.
                round.pills?.let { GuessPills(it) }
                // As large as what is around it allows, also with the keyboard up.
                Box(Modifier.weight(1f, fill = false), contentAlignment = Alignment.Center) {
                    DrawingCanvas(round, actions, Modifier.aspectRatio(1f))
                }
                Column(
                    if (round.role == QuickDrawContent.Role.REVEAL) {
                        Modifier.heightIn(max = this@BoxWithConstraints.maxHeight * 0.35f).verticalScroll(rememberScrollState())
                    } else {
                        Modifier
                    },
                    verticalArrangement = spacing,
                ) { BelowCanvas(round, actions, isTight) }
            }
        }
    }

@Composable
private fun Heading(round: QuickDrawContent.Round, isTight: Boolean = false) = Row(
    Modifier.fillMaxWidth(),
    horizontalArrangement = Arrangement.spacedBy(12.dp),
    verticalAlignment = Alignment.CenterVertically,
) {
    Column(Modifier.weight(1f).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }) {
        if (!isTight) Text(round.round, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(
            // What became of the last guess has no other place then.
            round.message?.takeIf { isTight } ?: round.title,
            style = if (isTight) MaterialTheme.typography.titleMedium else MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.SemiBold,
            maxLines = if (isTight) 1 else Int.MAX_VALUE,
        )
        round.detail?.let { detail ->
            Text(
                detail,
                style = MaterialTheme.typography.titleMedium,
                modifier = round.spokenDetail?.let { spoken -> Modifier.semantics { contentDescription = spoken } } ?: Modifier,
            )
        }
    }
    if (round.role != QuickDrawContent.Role.REVEAL) {
        val isEnding = round.secondsLeft <= HURRY_SECONDS
        Text(
            round.secondsLeft.toString(),
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
            color = if (isEnding) MaterialTheme.colorScheme.error else Color.Unspecified,
            modifier = Modifier.semantics { contentDescription = "${round.secondsLeft} seconds left" },
        )
    }
}

private const val HURRY_SECONDS = 10

@Composable
private fun DrawingCanvas(round: QuickDrawContent.Round, actions: QuickDrawActions, modifier: Modifier) {
    val isDrawer = round.role == QuickDrawContent.Role.DRAWER
    val shape = RoundedCornerShape(14.dp)
    Canvas(
        modifier
            .clip(shape)
            .background(Color.White)
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape)
            .semantics { contentDescription = if (isDrawer) "Canvas. Draw with one finger." else "The drawing" }
            .then(if (isDrawer) Modifier.systemGestureExclusion().drawWithFinger(actions) else Modifier),
    ) { round.parts.forEach { drawPart(it) } }
}

/** With the first finger; others do nothing. */
private fun Modifier.drawWithFinger(actions: QuickDrawActions): Modifier = pointerInput(Unit) {
    fun place(at: Float, side: Int) = (at / side * QuickDraw.CANVAS_SIZE).toInt().coerceIn(0, QuickDraw.CANVAS_SIZE)
    fun report(position: Offset, action: (Int, Int) -> Unit) = action(place(position.x, size.width), place(position.y, size.height))
    awaitEachGesture {
        val down = awaitFirstDown()
        down.consume()
        report(down.position, actions.onPenDown)
        try {
            while (true) {
                val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                // Everything between two frames too, so fast curves stay round.
                change.historical.forEach { report(it.position, actions.onPenMove) }
                report(change.position, actions.onPenMove)
                change.consume()
                if (!change.pressed) break
            }
        } finally {
            actions.onPenUp()
        }
    }
}

private fun DrawScope.drawPart(part: StrokePart) {
    val scale = size.width / QuickDraw.CANVAS_SIZE
    val width = size.width * LINE_WIDTH
    val color = Color(part.color.argb)
    fun at(index: Int) = Offset(part.points[index] * scale, part.points[index + 1] * scale)
    if (part.points.size == 2) {
        drawCircle(color, radius = width / 2, center = at(0))
        return
    }
    val path = Path().apply {
        at(0).let { moveTo(it.x, it.y) }
        for (index in 2 until part.points.size step 2) at(index).let { lineTo(it.x, it.y) }
    }
    drawPath(path, color, style = Stroke(width, cap = StrokeCap.Round, join = StrokeJoin.Round))
}

/** Of the canvas. Keep the same on iPhone. */
private const val LINE_WIDTH = 0.014f

@Composable
private fun BelowCanvas(round: QuickDrawContent.Round, actions: QuickDrawActions, isTight: Boolean = false) {
    round.problem?.let { Problem(it) }
    when (round.role) {
        QuickDrawContent.Role.DRAWER -> {
            Colors(round.color, actions.onColor)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = actions.onUndo, enabled = round.canErase) {
                    Icon(Icons.AutoMirrored.Outlined.Undo, contentDescription = null)
                    Text("Undo", Modifier.padding(start = 8.dp))
                }
                TextButton(onClick = actions.onClear, enabled = round.canErase) {
                    Icon(Icons.Outlined.Delete, contentDescription = null)
                    Text("Clear", Modifier.padding(start = 8.dp))
                }
            }
        }
        QuickDrawContent.Role.GUESSER -> {
            if (!isTight) Guesses(round.guesses)
            GuessField(round, actions, isTight)
        }
        QuickDrawContent.Role.REVEAL -> Scores(round.scores)
    }
}

@Composable
private fun Colors(selected: DrawColor, onColor: (DrawColor) -> Unit) =
    Row(Modifier.fillMaxWidth().selectableGroup(), horizontalArrangement = Arrangement.SpaceBetween) {
        DrawColor.entries.forEach { color ->
            val isSelected = color == selected
            Box(
                Modifier
                    .weight(1f)
                    .heightIn(min = 48.dp)
                    .selectable(isSelected, role = Role.RadioButton, onClick = { onColor(color) })
                    .semantics { contentDescription = color.label },
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    Modifier
                        .size(38.dp)
                        .border(3.dp, if (isSelected) MaterialTheme.colorScheme.primary else Color.Transparent, CircleShape)
                        .padding(6.dp)
                        .background(Color(color.argb), CircleShape)
                        // Black on a dark screen.
                        .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape),
                )
            }
        }
    }

@Composable
private fun Guesses(guesses: List<String>) = Column(Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite }) {
    guesses.forEach {
        Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
    }
}

@Composable
private fun GuessField(round: QuickDrawContent.Round, actions: QuickDrawActions, isTight: Boolean) = OutlinedTextField(
    value = round.typed,
    onValueChange = actions.onType,
    modifier = Modifier.fillMaxWidth(),
    placeholder = { Text("What is it?") },
    supportingText = round.message?.takeUnless { isTight }?.let { message ->
        { Text(message, textAlign = TextAlign.Start, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
    },
    trailingIcon = {
        IconButton(onClick = actions.onGuess, enabled = round.typed.isNotBlank()) {
            Icon(Icons.AutoMirrored.Filled.Send, contentDescription = "Guess")
        }
    },
    singleLine = true,
    // Without suggestions covering the canvas, and the keyboard stays for the next guess.
    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, imeAction = ImeAction.Send),
    keyboardActions = KeyboardActions(onSend = { actions.onGuess() }),
)
