package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.FormattedText

/**
 * Opened by a long press on Send. Tapping an effect chooses it and shows how it looks; Send sends the
 * message with it. Closing the sheet any other way leaves the draft as it was.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun EffectPickerSheet(
    text: FormattedText,
    start: MessageEffect?,
    colors: BubbleColors,
    onSend: (MessageEffect?) -> Unit,
    onClose: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onClose,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        EffectPicker(text, start, colors, onSend)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun EffectPicker(
    text: FormattedText,
    start: MessageEffect?,
    colors: BubbleColors,
    onSend: (MessageEffect?) -> Unit,
) {
    var chosen by rememberSaveable { mutableStateOf(start) }
    val effects = remember { MessageEffects() }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(
                "Send with an effect",
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.weight(1f).semantics { heading() },
            )
            Button(onClick = { onSend(chosen) }) { Text("Send") }
        }
        EffectPreview(effects, previewMessage(text, chosen), colors, Modifier.padding(vertical = 8.dp))
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).selectableGroup()) {
            fun choose(effect: MessageEffect?) {
                chosen = effect
                effects.stop()
                // Invisible ink starts hidden, and shows the words with a tap on the message.
                if (effect != null && effect != MessageEffect.INVISIBLE_INK) {
                    effects.tapped(previewMessage(text, effect), animationsAreOn())
                }
            }
            EffectChip(null, chosen == null) { choose(null) }
            MessageEffect.Group.entries.forEach { group ->
                Text(
                    group.label,
                    Modifier.padding(top = 6.dp).semantics { heading() },
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                FlowRow {
                    group.effects.forEach { effect -> EffectChip(effect, chosen == effect) { choose(effect) } }
                }
            }
        }
    }
}

private fun previewMessage(text: FormattedText, effect: MessageEffect?): Message {
    val trimmed = text.trimmed()
    return Message(
        id = "preview",
        chatId = "",
        senderId = "",
        type = MessageType.TEXT,
        text = trimmed.text,
        formatting = trimmed.toWire(),
        effect = effect,
        createdAtEpochMs = 0,
    )
}

/** A small piece of chat with the message in it. */
@Composable
private fun EffectPreview(effects: MessageEffects, message: Message, colors: BubbleColors, modifier: Modifier) {
    val effect = RowEffect.of(effects, message)
    val body = rememberMessageText(message, colors.text, colors.solid.toRgb(), isHidden = effect?.isHidden == true)
    val hasBubble = body.hasBubble(hasEffect = effect != null)
    Box(
        modifier
            .fillMaxWidth()
            .height(150.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(MaterialTheme.colorScheme.background),
    ) {
        Box(Modifier.matchParentSize().effectShake(effects).padding(12.dp), contentAlignment = Alignment.CenterEnd) {
            FormattedMessageText(
                body,
                color = colors.text,
                modifier = Modifier
                    .effectMotion(effect, side = 1f)
                    .widthIn(max = 280.dp)
                    .heightIn(max = 110.dp)
                    .bubbleFill(hasBubble, colors)
                    .clip(RoundedCornerShape(18.dp))
                    .messageLongPress(body.hasLinks, onLongPress = {}, effect)
                    .bubblePadding(hasBubble)
                    .invisibleInk(effect, colors.text),
            )
        }
        EffectOverlay(effects, Modifier.matchParentSize())
    }
}

/** @param effect Null for "None". */
@Composable
internal fun EffectChip(effect: MessageEffect?, isOn: Boolean, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Box(
        Modifier
            .height(48.dp)
            .selectable(isOn, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 3.dp, vertical = 5.dp)
            .background(if (isOn) scheme.primary else scheme.surfaceVariant, RoundedCornerShape(19.dp))
            .padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            if (effect == null) "None" else "${effect.symbol} ${effect.label}",
            color = if (isOn) scheme.onPrimary else scheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = if (isOn) FontWeight.SemiBold else null,
        )
    }
}
