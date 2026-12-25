package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.util.BigEmoji
import com.ktw.circumvent.util.FormattedLine
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.LineFormat
import com.ktw.circumvent.util.MessageLink
import com.ktw.circumvent.util.MessageLinks
import com.ktw.circumvent.util.MessageMentions
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.TextFormat

// Formatted message text in every thread style. Same as FormattedMessageText.swift on the iPhone.

/** Small and large text next to the normal size of a thread style, in the iPhone's proportions. */
internal enum class MessageTextSizes(
    val small: TextUnit,
    val large: TextUnit,
    /** For messages of only one, two or three emoji. Three with spaces still fit on a Sticky Note. */
    private val bigEmoji: List<TextUnit> = listOf(64.sp, 54.sp, 46.sp),
) {
    BODY(12.sp, 21.sp),
    COMPACT(11.sp, 20.sp, listOf(44.sp, 36.sp, 36.sp)),
    HANDWRITING(13.sp, 24.sp),
    ;

    fun bigEmoji(count: Int): TextUnit = bigEmoji[count - 1]
}

/** Low, so picked colors stay as picked unless they would all but vanish. The same as on the iPhone. */
private const val MIN_CONTRAST = 2.0

/**
 * Color for text of [format] on [background]; null keeps the message's own text color. A picked
 * color is moved toward black or white only when it would hardly show.
 */
internal fun formattedTextColor(format: TextFormat, background: RgbColor): RgbColor? {
    val highlight = format.highlight?.color
    return format.color?.readableOn(highlight ?: background, MIN_CONTRAST)
        // Highlights are light in dark mode too.
        ?: highlight?.let { RgbColor(0, 0, 0) }
}

/** The part of [words] from [start] to [end], with its formatting and its [links] tappable. */
internal fun formattedString(
    words: FormattedText,
    links: List<MessageLink>,
    textColor: Color,
    background: RgbColor,
    sizes: MessageTextSizes,
    start: Int = 0,
    end: Int = words.text.length,
    /** Names of mentioned people, which stand out. */
    mentions: List<IntRange> = emptyList(),
    onOpen: (String) -> Unit,
): AnnotatedString = buildAnnotatedString {
    append(words.text.substring(start, end))
    words.formatRuns.forEach { run ->
        val from = maxOf(run.start, start)
        val to = minOf(run.end, end)
        if (from < to && run.format != TextFormat.plain) {
            addStyle(run.format.spanStyle(background, sizes), from - start, to - start)
        }
        mentions.forEach { mention ->
            val mentionFrom = maxOf(from, mention.first)
            val mentionTo = minOf(to, mention.last + 1)
            if (mentionFrom < mentionTo) {
                // A tint of the text's own color: visible on every bubble. A picked highlight stays.
                val tint = if (run.format.highlight == null) textColor.copy(alpha = 0.15f) else Color.Unspecified
                addStyle(SpanStyle(fontWeight = FontWeight.Bold, background = tint), mentionFrom - start, mentionTo - start)
            }
        }
        links.forEach { link ->
            val linkFrom = maxOf(from, link.start)
            val linkTo = minOf(to, link.end)
            // Underlined in the text's own color: readable on every bubble.
            if (linkFrom < linkTo) {
                val color = formattedTextColor(run.format, background)?.toColor() ?: textColor
                val style = SpanStyle(color = color, textDecoration = run.format.copy(underline = true).decoration)
                addStyle(style, linkFrom - start, linkTo - start)
            }
        }
    }
    // Already styled above, run by run; a style here would replace the formatting.
    val unstyled = TextLinkStyles(SpanStyle())
    links.forEach { link ->
        val from = maxOf(link.start, start)
        val to = minOf(link.end, end)
        if (from < to) addLink(LinkAnnotation.Url(link.url, unstyled) { onOpen(link.url) }, from - start, to - start)
    }
}

private val TextFormat.decoration: TextDecoration?
    get() = listOfNotNull(
        TextDecoration.Underline.takeIf { underline },
        TextDecoration.LineThrough.takeIf { strikethrough },
    ).takeIf { it.isNotEmpty() }?.let(TextDecoration::combine)

private fun TextFormat.spanStyle(background: RgbColor, sizes: MessageTextSizes) = SpanStyle(
    color = formattedTextColor(this, background)?.toColor() ?: Color.Unspecified,
    fontSize = when (size) {
        TextFormat.Size.SMALL -> sizes.small
        TextFormat.Size.NORMAL -> TextUnit.Unspecified
        TextFormat.Size.LARGE -> sizes.large
    },
    fontWeight = FontWeight.Bold.takeIf { bold },
    fontStyle = FontStyle.Italic.takeIf { italic },
    background = highlight?.color?.toColor() ?: Color.Unspecified,
    textDecoration = decoration,
)

/**
 * @property lines What to show for each of the words' lines; all in one when none has a list or alignment.
 * @property bigEmojiSize Set when the message is only a few emoji, which are shown big; see [BigEmoji].
 */
internal class MessageText(
    val words: FormattedText,
    val lines: List<AnnotatedString>,
    val hasLinks: Boolean,
    val bigEmojiSize: TextUnit? = null,
) {
    /**
     * Big emoji stand on their own like a picture. Effects need the bubble, for their marker and
     * Invisible Ink.
     */
    fun hasBubble(hasEffect: Boolean): Boolean = hasEffect || bigEmojiSize == null
}

/** The bubble's color behind the text; none when [isShown] is false, see [MessageText.hasBubble]. */
internal fun Modifier.bubbleFill(isShown: Boolean, colors: BubbleColors): Modifier =
    if (isShown) background(colors.fill, RoundedCornerShape(18.dp)) else this

internal fun Modifier.bubblePadding(hasBubble: Boolean): Modifier =
    if (hasBubble) padding(horizontal = 12.dp, vertical = 8.dp) else padding(horizontal = 4.dp)

/**
 * A text message's words, ready to show.
 *
 * @param color The message's own text color.
 * @param background What is behind the text, to keep picked colors visible.
 */
@Composable
internal fun rememberMessageText(
    message: Message,
    color: Color,
    background: RgbColor,
    sizes: MessageTextSizes = MessageTextSizes.BODY,
    /** Nothing in it can be tapped while it can't be read. */
    isHidden: Boolean = false,
): MessageText {
    val context = LocalContext.current
    return remember(message, color, background, sizes, isHidden, context) {
        val words = MessageHelpers.formattedText(message)
        val links = if (isHidden) emptyList() else MessageLinks.find(words.text)
        val mentions = MessageMentions.ranges(words.text, message.mentions.values)
        fun part(start: Int, end: Int) = formattedString(words, links, color, background, sizes, start, end, mentions) {
            openMessageLink(context, it)
        }
        val lines = if (words.hasPlainLines) {
            listOf(part(0, words.text.length))
        } else {
            words.formattedLines.map { part(it.start, it.end) }
        }
        MessageText(words, lines, links.isNotEmpty(), BigEmoji.count(words)?.let(sizes::bigEmoji))
    }
}

/** @param prefix Goes in front on the same line; only for text without lists or alignment. */
@Composable
internal fun FormattedMessageText(
    body: MessageText,
    modifier: Modifier = Modifier,
    color: Color = Color.Unspecified,
    style: TextStyle = LocalTextStyle.current,
    prefix: AnnotatedString? = null,
) {
    if (body.bigEmojiSize != null && prefix == null) {
        // The line height is for normal text, and would cut these off.
        val emojiStyle = style.copy(fontSize = body.bigEmojiSize, lineHeight = TextUnit.Unspecified, fontFamily = null)
        Text(body.words.text, modifier, color, style = emojiStyle)
        return
    }
    // A fixed line height would squeeze lines with large text together.
    val textStyle = if (body.words.hasLargeText) {
        style.copy(
            lineHeightStyle = (style.lineHeightStyle ?: LineHeightStyle.Default)
                .copy(mode = LineHeightStyle.Mode.Minimum),
        )
    } else {
        style
    }
    if (body.words.hasPlainLines) {
        val text = body.lines.single()
        Text(if (prefix == null) text else prefix + text, modifier, color, style = textStyle)
        return
    }
    val lines = body.words.formattedLines
    // Centered and right-aligned lines need room to be aligned in.
    val needsFullWidth = lines.any { it.format.alignment != LineFormat.Alignment.LEFT }
    // Read aloud as one message.
    Column(modifier.semantics(mergeDescendants = true) {}.then(if (needsFullWidth) Modifier.fillMaxWidth() else Modifier)) {
        lines.forEachIndexed { index, line ->
            val alignment = when (line.format.alignment) {
                LineFormat.Alignment.LEFT -> Alignment.Start
                LineFormat.Alignment.CENTER -> Alignment.CenterHorizontally
                LineFormat.Alignment.RIGHT -> Alignment.End
            }
            MessageLine(line, body.lines[index], color, textStyle, Modifier.align(alignment))
        }
    }
}

@Composable
private fun MessageLine(line: FormattedLine, text: AnnotatedString, color: Color, style: TextStyle, modifier: Modifier) =
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        line.marker?.let { marker ->
            Text(
                marker,
                Modifier.alignByBaseline().widthIn(min = 18.dp * LocalDensity.current.fontScale),
                color,
                textAlign = TextAlign.End,
                softWrap = false,
                // Digits of one width, so numbered lines start at the same spot.
                style = style.copy(fontFeatureSettings = "tnum"),
            )
        }
        Text(
            text,
            Modifier.alignByBaseline().weight(1f, fill = false),
            color,
            textAlign = when (line.format.alignment) {
                LineFormat.Alignment.LEFT -> TextAlign.Start
                LineFormat.Alignment.CENTER -> TextAlign.Center
                LineFormat.Alignment.RIGHT -> TextAlign.End
            },
            style = style,
        )
    }
