package com.ktw.circumvent.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventTimeoutCancellationException
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextDecoration
import androidx.core.net.toUri
import com.ktw.circumvent.util.MessageLink

/** [text] with its [links] tappable, underlined in the text's own color: readable on every bubble. */
fun linkedText(text: String, links: List<MessageLink>, color: Color, onOpen: (String) -> Unit): AnnotatedString =
    buildAnnotatedString {
        append(text)
        val styles = TextLinkStyles(SpanStyle(color = color, textDecoration = TextDecoration.Underline))
        links.forEach { link ->
            addLink(LinkAnnotation.Url(link.url, styles) { onOpen(link.url) }, link.start, link.end)
        }
    }

/** Messages come from other people, so nothing that opens some other app. */
fun messageLinkAction(url: String): String? =
    when (url.substringBefore(':')) {
        "http", "https" -> Intent.ACTION_VIEW
        "mailto" -> Intent.ACTION_SENDTO
        // Shows the number in the phone app; does not call.
        "tel" -> Intent.ACTION_DIAL
        else -> null
    }

fun openMessageLink(context: Context, url: String) {
    val action = messageLinkAction(url) ?: return
    try {
        context.startActivity(Intent(action, url.toUri()))
    } catch (_: ActivityNotFoundException) {
        Toast.makeText(context, "No app found to open this.", Toast.LENGTH_LONG).show()
    }
}

/** Long press that works on the links of a text too, without also opening them. */
@Composable
fun Modifier.onLongPressOverLinks(onLongPress: () -> Unit): Modifier {
    val action by rememberUpdatedState(onLongPress)
    val haptics = LocalHapticFeedback.current
    return this
        .semantics {
            onLongClick {
                action()
                true
            }
        }
        .pointerInput(haptics) {
            awaitEachGesture {
                // In the initial pass, because a link keeps the touch to itself afterwards.
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                try {
                    withTimeout(viewConfiguration.longPressTimeoutMillis) {
                        while (true) {
                            val event = awaitPointerEvent(PointerEventPass.Initial)
                            val touch = event.changes.firstOrNull { it.id == down.id }
                            if (event.changes.size > 1 || touch == null || !touch.pressed) break
                            // Scrolling.
                            if ((touch.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                        }
                    }
                } catch (_: PointerEventTimeoutCancellationException) {
                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    action()
                    // Lifting the finger now is not a tap on the link.
                    do {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        event.changes.forEach { it.consume() }
                    } while (event.changes.any { it.pressed })
                }
            }
        }
}
