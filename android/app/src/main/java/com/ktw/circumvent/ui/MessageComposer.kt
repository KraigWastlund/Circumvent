package com.ktw.circumvent.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.content.contentReceiver
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.outlined.Abc
import androidx.compose.material.icons.outlined.AddCircleOutline
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Diamond
import androidx.compose.material.icons.outlined.GifBox
import androidx.compose.material.icons.outlined.Draw
import androidx.compose.material.icons.outlined.Grid4x4
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material.icons.outlined.LocalFireDepartment
import androidx.compose.material.icons.outlined.Pin
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Quiz
import androidx.compose.material.icons.outlined.SportsEsports
import androidx.compose.material.icons.outlined.TextFormat
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.Links
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.model.QuickDraw
import com.ktw.circumvent.model.Sprint2048
import com.ktw.circumvent.model.SudokuMini
import com.ktw.circumvent.model.Trivia
import com.ktw.circumvent.model.TriviaLevel
import com.ktw.circumvent.model.WordBomb
import com.ktw.circumvent.model.WordGuess
import com.ktw.circumvent.model.WordHunt
import kotlin.math.floor
import kotlinx.coroutines.flow.drop

/** One row of the + menu. With [choices] it shows those instead, and [onClick] does nothing. */
class ComposerMenuItem(
    val label: String,
    val icon: ImageVector? = null,
    val choices: List<ComposerMenuItem> = emptyList(),
    val onClick: () -> Unit = {},
)

/** What the + button offers. Leave out what doesn't work (yet); with nothing left there is no button. */
class ComposerMenu(
    private val onPhotoLibrary: (() -> Unit)? = null,
    private val onTakePhoto: (() -> Unit)? = null,
    private val onTakeVideo: (() -> Unit)? = null,
    private val onGif: (() -> Unit)? = null,
    private val onWordGuess: (() -> Unit)? = null,
    private val onLists: (() -> Unit)? = null,
    private val onFormat: (() -> Unit)? = null,
    /** The draft has formatting, which the message box itself doesn't show. */
    val hasFormatting: Boolean = false,
    /** Goes with the draft; was chosen in the formatting editor. */
    private val effect: MessageEffect? = null,
    /** Starts a game of Trivia of a level. */
    private val onTrivia: ((TriviaLevel) -> Unit)? = null,
    /** Enough questions are loaded (`GameRepository.observeTriviaReady`). Without them there is no Trivia row. */
    private val isTriviaReady: Boolean = false,
    private val onGemBlitz: (() -> Unit)? = null,
    private val onWordHunt: (() -> Unit)? = null,
    private val onLinks: (() -> Unit)? = null,
    private val onSprint: (() -> Unit)? = null,
    private val onSudoku: (() -> Unit)? = null,
    private val onWordBomb: (() -> Unit)? = null,
    private val onQuickDraw: (() -> Unit)? = null,
) {
    /** Marks the + button when the draft has more than the message box shows. */
    val badge: String? get() = effect?.symbol ?: "Aa".takeIf { hasFormatting }

    /** The badge for TalkBack. */
    val draftState: String?
        get() = listOfNotNull("formatting".takeIf { hasFormatting }, effect?.let { "the ${it.label} effect" })
            .takeIf { it.isNotEmpty() }?.joinToString(" and ", prefix = "Draft has ")

    private val games: List<ComposerMenuItem>
        get() = listOfNotNull(
            onTrivia?.takeIf { isTriviaReady }?.let { start ->
                ComposerMenuItem(
                    Trivia.NAME,
                    Icons.Outlined.Quiz,
                    TriviaLevel.entries.map { level -> ComposerMenuItem(level.label) { start(level) } },
                )
            },
            onWordGuess?.let { ComposerMenuItem(WordGuess.NAME, Icons.Outlined.Abc, onClick = it) },
            onGemBlitz?.let { ComposerMenuItem(GemBlitz.NAME, Icons.Outlined.Diamond, onClick = it) },
            onWordHunt?.let { ComposerMenuItem(WordHunt.NAME, Icons.Outlined.GridView, onClick = it) },
            onLinks?.let { ComposerMenuItem(Links.NAME, Icons.Outlined.Link, onClick = it) },
            onSprint?.let { ComposerMenuItem(Sprint2048.NAME, Icons.Outlined.Grid4x4, onClick = it) },
            onSudoku?.let { ComposerMenuItem(SudokuMini.NAME, Icons.Outlined.Pin, onClick = it) },
            onWordBomb?.let { ComposerMenuItem(WordBomb.NAME, Icons.Outlined.LocalFireDepartment, onClick = it) },
            onQuickDraw?.let { ComposerMenuItem(QuickDraw.NAME, Icons.Outlined.Draw, onClick = it) },
        )

    val items: List<ComposerMenuItem>
        get() = listOfNotNull(
            onPhotoLibrary?.let { ComposerMenuItem("Photo Library", Icons.Outlined.PhotoLibrary, onClick = it) },
            // Two rows: Android's camera apps take either photos or videos for another app.
            onTakePhoto?.let { ComposerMenuItem("Take Photo", Icons.Outlined.PhotoCamera, onClick = it) },
            onTakeVideo?.let { ComposerMenuItem("Take Video", Icons.Outlined.Videocam, onClick = it) },
            onGif?.let { ComposerMenuItem("GIF", Icons.Outlined.GifBox, onClick = it) },
            games.takeIf { it.isNotEmpty() }?.let { ComposerMenuItem("Game", Icons.Outlined.SportsEsports, it) },
            onLists?.let { ComposerMenuItem("Lists", Icons.Outlined.Checklist, onClick = it) },
            onFormat?.let {
                ComposerMenuItem(if (badge != null) "Edit Formatting" else "Format Text", Icons.Outlined.TextFormat, onClick = it)
            },
        )

    /** The choices behind the [rows] that were tapped, or the whole menu when one of them is gone meanwhile. */
    fun itemsBehind(rows: List<String>): List<ComposerMenuItem> =
        rows.fold(items) { shown, label -> shown.firstOrNull { it.label == label }?.choices ?: return items }
}

internal const val COMPOSER_MAX_LINES = 7

/**
 * How many lines the box may grow to: fewer where seven would leave no room for the messages, such
 * as in landscape, on a small phone with the keyboard up, or with very large text.
 */
internal fun composerMaxLines(availableHeight: Float, reservedHeight: Float, lineHeight: Float): Int {
    // Not laid out yet.
    if (availableHeight <= 0 || lineHeight <= 0) return COMPOSER_MAX_LINES
    return floor((availableHeight - reservedHeight) / lineHeight).toInt().coerceIn(1, COMPOSER_MAX_LINES)
}

/** Kept free above the text: two short messages, and the padding of the box and its row. */
private val ReservedHeight = 136.dp

/**
 * The row under the messages: +, the message box, the video button, the microphone and Send, all in line with the last line of text.
 * [availableHeight] is the height in pixels that the messages and this row share.
 */
@Composable
fun MessageComposer(
    draft: ComposerDraft,
    menu: ComposerMenu,
    availableHeight: () -> Int,
    onDraftChanged: (String) -> Unit,
    onSend: () -> Unit,
    onPastePictures: (PastedPictures) -> Unit,
    modifier: Modifier = Modifier,
    /** Picked photos or videos are above the message box, and can be sent without text. */
    hasMedia: Boolean = false,
    /** Null when voice messages can't be recorded. */
    voice: VoiceControls? = null,
    /** Null without a front camera. */
    video: VideoClipControls? = null,
    /** Takes the place of the video button and the microphone. Null when each has its own button. */
    picker: RecordPicker? = null,
    /** Long press on Send: choose an effect for the message first. */
    onChooseEffect: () -> Unit = {},
) {
    val currentOnDraftChanged by rememberUpdatedState(onDraftChanged)
    LaunchedEffect(draft) {
        // Only changes: coming back to a chat with a draft isn't typing.
        snapshotFlow { draft.text }.drop(1).collect { currentOnDraftChanged(it) }
    }
    val hasText by remember(draft) { derivedStateOf { draft.fieldState.text.isNotBlank() } }

    Row(modifier.composerBar().fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.Bottom) {
        val isRecordingVoice = voice?.recorder?.isActive == true
        val isRecordingVideo = video?.recorder?.isActive == true
        val isRecording = isRecordingVoice || isRecordingVideo
        Box(Modifier.weight(1f)) {
            // Only hidden while recording, so the keyboard stays and nothing moves under a held finger.
            Row(
                if (isRecording) Modifier.alpha(0f).clearAndSetSemantics {} else Modifier,
                verticalAlignment = Alignment.Bottom,
            ) {
                AttachmentButton(menu)
                MessageBox(draft, availableHeight, onPastePictures, Modifier.weight(1f))
            }
            if (isRecording) {
                // Keeps touches from the hidden message box.
                Box(Modifier.matchParentSize().pointerInput(Unit) {}, contentAlignment = Alignment.BottomCenter) {
                    if (isRecordingVideo) VideoClipBar(video) else if (isRecordingVoice) VoiceRecordingBar(voice)
                }
            }
        }
        // The button being held must stay where it is: what goes away left of it makes room for the
        // bar, and the microphone right of it leaves its place empty.
        if (picker != null) {
            if (!isRecording || voice?.isHeld == true || video?.isHeld == true) RecordPickerButton(picker)
        } else if (video != null && !isRecordingVoice && (!isRecordingVideo || video.recorder.isHeld)) {
            VideoClipButton(video)
        }
        if (voice != null && picker == null) {
            if (!isRecording || voice.recorder.isHeld) {
                VoiceMicButton(voice)
            } else if (video?.recorder?.isHeld == true) {
                Spacer(Modifier.size(48.dp))
            }
        }
        SendButton(
            label = if (isRecordingVideo) "Send video message" else if (isRecordingVoice) "Send voice message" else "Send",
            enabled = when {
                isRecordingVideo -> !video.recorder.isHeld
                isRecordingVoice -> !voice.recorder.isHeld
                else -> hasText || hasMedia
            },
            onClick = {
                when {
                    isRecordingVideo -> video.send()
                    isRecordingVoice -> voice.send()
                    else -> onSend()
                }
            },
            onLongClick = onChooseEffect.takeIf { hasText && !isRecording },
        )
    }
}

/** Looks like an IconButton, which has no long press. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SendButton(label: String, enabled: Boolean, onClick: () -> Unit, onLongClick: (() -> Unit)?) = Box(
    Modifier
        .composerButtonBacking()
        .size(48.dp)
        .clip(CircleShape)
        .combinedClickable(
            enabled = enabled,
            role = Role.Button,
            onLongClickLabel = "Send with an effect".takeIf { onLongClick != null },
            onLongClick = onLongClick,
            onClick = onClick,
        ),
    contentAlignment = Alignment.Center,
) {
    val scheme = MaterialTheme.colorScheme
    Icon(
        Icons.AutoMirrored.Filled.Send,
        contentDescription = label,
        tint = if (enabled) scheme.primary else scheme.onSurface.copy(alpha = 0.38f),
    )
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun MessageBox(
    draft: ComposerDraft,
    availableHeight: () -> Int,
    onPastePictures: (PastedPictures) -> Unit,
    modifier: Modifier = Modifier,
) {
    val style = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface)
    val density = LocalDensity.current
    val currentAvailableHeight by rememberUpdatedState(availableHeight)
    val maxLines by remember(density, style.lineHeight) {
        derivedStateOf {
            with(density) {
                composerMaxLines(currentAvailableHeight().toFloat(), ReservedHeight.toPx(), style.lineHeight.toPx())
            }
        }
    }
    val resolver = LocalContext.current.contentResolver
    val currentOnPastePictures by rememberUpdatedState(onPastePictures)
    val contentListener = remember(resolver, draft) {
        ComposerContentListener(resolver, onText = draft::willPaste, onPictures = { currentOnPastePictures(it) })
    }

    val accent = MaterialTheme.colorScheme.primary
    val mentionHighlight = remember(draft, accent) {
        draft.mentionHighlight(SpanStyle(color = accent, background = accent.copy(alpha = 0.12f)))
    }

    BasicTextField(
        state = draft.fieldState,
        modifier = modifier.contentReceiver(contentListener),
        inputTransformation = draft.inputFilter,
        outputTransformation = mentionHighlight,
        textStyle = style,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
        lineLimits = TextFieldLineLimits.MultiLine(maxHeightInLines = maxLines),
        cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
        decorator = { innerTextField ->
            Box(
                Modifier
                    // Half the one-line height. Fixed, so the corners don't cut into a tall box.
                    .background(composerFill(), RoundedCornerShape(24.dp))
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                // Part of the field for TalkBack, which reads it as the empty box's name.
                if (draft.fieldState.text.isEmpty()) {
                    Text("Message", style = style, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                innerTextField()
            }
        },
    )
}

/** The + button with everything that can be added to a message. */
@Composable
private fun AttachmentButton(menu: ComposerMenu) {
    val items = menu.items
    if (items.isEmpty()) return
    var isOpen by remember { mutableStateOf(false) }
    // The rows that were tapped to get to the choices that show, in place of the whole menu.
    var openRows by remember { mutableStateOf(emptyList<String>()) }
    Box {
        IconButton(
            onClick = {
                openRows = emptyList()
                isOpen = true
            },
            modifier = Modifier.composerButtonBacking().semantics {
                menu.draftState?.let { stateDescription = it }
            },
        ) {
            Icon(Icons.Outlined.AddCircleOutline, contentDescription = "Add to message")
        }
        menu.badge?.let { badge ->
            Text(
                badge,
                fontSize = 9.sp,
                lineHeight = 12.sp,
                fontWeight = FontWeight.Bold,
                color = MaterialTheme.colorScheme.onPrimary,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(4.dp)
                    .background(MaterialTheme.colorScheme.primary, CircleShape)
                    .padding(horizontal = 4.dp)
                    // The button already says it.
                    .clearAndSetSemantics {},
            )
        }
        DropdownMenu(expanded = isOpen, onDismissRequest = { isOpen = false }) {
            menu.itemsBehind(openRows).forEach { item ->
                DropdownMenuItem(
                    text = { Text(item.label) },
                    leadingIcon = item.icon?.let { icon -> { Icon(icon, contentDescription = null) } },
                    onClick = {
                        if (item.choices.isNotEmpty()) {
                            openRows = openRows + item.label
                        } else {
                            isOpen = false
                            item.onClick()
                        }
                    },
                )
            }
        }
    }
}
