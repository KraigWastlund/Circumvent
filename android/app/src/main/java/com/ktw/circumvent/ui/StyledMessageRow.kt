package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.DeviceFontFamilyName
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.ThreadStyle
import com.ktw.circumvent.ui.theme.LightColors
import com.ktw.circumvent.util.BigEmoji
import com.ktw.circumvent.util.ImageSizing
import com.ktw.circumvent.util.MessageEditing
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.StickyNote
import com.ktw.circumvent.util.TapbackAggregate
import com.ktw.circumvent.util.ThreadGlass
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

internal data class MessageSender(val name: String, val colorHex: String, val photoURL: String?) {
    val color: RgbColor
        get() = RgbColor.parse(colorHex) ?: RgbColor.parse(AvatarPalette.colors.first())!!
}

/** What is shown in place of a message deleted for everyone. */
internal data class Tombstone(val text: String, val timeText: String)

/** Colors of the thread styles that don't come straight from the theme. */
internal object ThreadStyleColors {
    private val black = RgbColor(0, 0, 0)

    /** A Notes card tinted with the sender's color. */
    fun noteCard(sender: RgbColor, plainCard: RgbColor): RgbColor = plainCard.mixedWith(sender, 0.22)

    /** A bar or card edge, which only has to be seen, so it stays truer to the picked color. */
    fun edge(sender: RgbColor, background: RgbColor): RgbColor = sender.readableOn(background, contrast = 1.5)

    /** Voice messages on an already colored card or paper. */
    fun voiceFill(card: RgbColor, background: RgbColor): RgbColor = card.mixedWith(background, 0.7)

    /** Where the paper of a sticky note is darkest. */
    fun paperShade(paper: RgbColor): RgbColor = paper.mixedWith(black, PAPER_SHADE.toDouble())

    const val PAPER_SHADE = 0.06f
}

private val LeftAlignedAvatar = 36.dp
private val LeftAlignedGutter = 8.dp
private val AccentBar = 3.dp

/** From the avatar column to the text: the sender's color bar and the space after it. */
private val LeftAlignedBarInset = 10.dp
private val CompactAvatar = 20.dp
private val CompactGutter = 6.dp
private val NoteEdge = 5.dp
private val NoteShape = RoundedCornerShape(16.dp)
private val StickyPadding = 12.dp

/** Android's neat print handwriting, the closest to the iPhone's. Phones without it use their normal font. */
private val Handwriting = FontFamily(Font(DeviceFontFamilyName("casual")))

/** Where pending photos and voice messages line up with the user's own messages; null is on the right. */
internal val ThreadStyle.pendingMediaInset: Dp?
    get() = when (this) {
        ThreadStyle.BUBBLES -> null
        ThreadStyle.LEFT_ALIGNED -> LeftAlignedAvatar + LeftAlignedGutter + LeftAlignedBarInset
        ThreadStyle.COMPACT -> CompactAvatar + CompactGutter
        ThreadStyle.NOTES, ThreadStyle.STICKY_NOTE -> 4.dp
    }

/** Voice messages outside Bubbles, where the sender's color is on the name and bar instead. */
@Composable
internal fun plainVoiceColors() = with(MaterialTheme.colorScheme) { BubbleColors(surfaceVariant, onSurface) }

/**
 * One message in the Left Aligned, Compact, Notes and Sticky Note styles. (Bubbles uses
 * `MessageBubble`.) Same as StyledMessageRow in ThreadStyleViews.swift on the iPhone.
 *
 * @param startsRun Left Aligned: first message of a sender run, which shows photo and name.
 * @param tombstone Set when the message is deleted.
 */
@Composable
internal fun StyledMessageRow(
    style: ThreadStyle,
    message: Message,
    sender: MessageSender,
    startsRun: Boolean,
    statusText: String?,
    currentUid: String,
    tombstone: Tombstone?,
    menuOpen: Boolean,
    onLongPress: () -> Unit,
    onMenuTarget: (MessageMenuTarget) -> Unit,
    onOpenMedia: () -> Unit,
    onInspect: (TapbackAggregate) -> Unit,
    effect: RowEffect? = null,
    game: GameCardInfo? = null,
    isBookmarked: Boolean = false,
) {
    val row = StyledRow(
        message, sender, startsRun, statusText, currentUid, tombstone,
        menuTarget = Modifier.messageMenuTarget(menuOpen, onMenuTarget).effectMotion(effect),
        onLongPress, onOpenMedia, onInspect, effect, game, isBookmarked,
    )
    // Over a photo all of these are see-through, so what's in them needs no backing of its own.
    CompositionLocalProvider(LocalThreadSurface provides LocalThreadSurface.current.inside) {
        when (style) {
            ThreadStyle.BUBBLES, ThreadStyle.LEFT_ALIGNED -> LeftAlignedRow(row)
            ThreadStyle.COMPACT -> CompactRow(row)
            ThreadStyle.NOTES -> NoteRow(row)
            ThreadStyle.STICKY_NOTE -> StickyNoteRow(row)
        }
    }
}

private class StyledRow(
    val message: Message,
    val sender: MessageSender,
    val startsRun: Boolean,
    val statusText: String?,
    val currentUid: String,
    val tombstone: Tombstone?,
    /** Goes on the part of the row that the menu highlights and effects move. */
    val menuTarget: Modifier,
    val onLongPress: () -> Unit,
    val onOpenMedia: () -> Unit,
    val onInspect: (TapbackAggregate) -> Unit,
    val effect: RowEffect?,
    val game: GameCardInfo?,
    val isBookmarked: Boolean,
) {
    val isHidden = effect?.isHidden == true
    val isDeleted get() = tombstone != null
    val isText = tombstone == null && !message.hasAttachment
    /** For TalkBack. */
    val text = if (isHidden) RowEffect.HIDDEN_TEXT else MessageHelpers.previewText(message)
}

// Shared pieces

@Composable
private fun Avatar(row: StyledRow, size: Dp) =
    AvatarCircle(row.sender.name, row.sender.colorHex, size.value.toInt(), row.sender.photoURL)

/**
 * The sender's name in their profile color, readable on [background]. Deleted messages stay neutral,
 * and so do names over a photo, where the message's edge and tint have the color.
 */
@Composable
private fun nameColor(row: StyledRow, background: RgbColor): Color =
    if (row.isDeleted || LocalThreadSurface.current.isOverPhoto) {
        LocalContentColor.current
    } else {
        row.sender.color.readableOn(background).toColor()
    }

/** Null for deleted messages, which stay neutral. */
private val StyledRow.tint: RgbColor? get() = sender.color.takeUnless { isDeleted }

/** See-through backing for a message on the background photo, with an edge in the sender's color. */
@Composable
private fun Modifier.photoPanel(row: StyledRow, edge: Dp, corner: Dp): Modifier {
    val scheme = MaterialTheme.colorScheme
    val tint = row.tint
    val fill = remember(scheme, tint) { scheme.panelColor(tint) }
    return clip(RoundedCornerShape(corner))
        .background(fill)
        .drawBehind { if (tint != null) drawLeadingStripe(tint.toColor(), edge) }
}

/** Everything but text: what is left of a deleted message, or its photo, video, GIF or voice. */
@Composable
private fun NonTextContent(
    row: StyledRow,
    voiceColors: BubbleColors,
    compact: Boolean = false,
    saveButton: SaveButtonPlacement = SaveButtonPlacement.AFTER,
) {
    val tombstone = row.tombstone
    if (tombstone != null) {
        DeletedMessageBubble(tombstone.text, tombstone.timeText)
    } else {
        WithSaveButton(row.message, saveButton) {
            MessageAttachment(row.message, row.currentUid, voiceColors, row.onOpenMedia, row.onLongPress, compact, row.game)
        }
    }
}

/**
 * Roughly what is behind the text, to keep the text colors people pick visible on it: [plain], or
 * the see-through panel when the chat has a background photo.
 */
@Composable
private fun textBackground(row: StyledRow, plain: RgbColor): RgbColor =
    if (LocalThreadSurface.current.isOverPhoto) MaterialTheme.colorScheme.panelColor(row.tint).toRgb() else plain

/**
 * The message's words. Normally as wide as there is room, so a long press works next to short ones
 * too; with [hugs] only as wide as they are, to leave more of a photo to see.
 * @param marksEffect Has the effect's marker, for messages without a card to put it on.
 */
@Composable
private fun BodyText(
    row: StyledRow,
    background: RgbColor,
    modifier: Modifier = Modifier,
    hugs: Boolean = false,
    marksEffect: Boolean = false,
) {
    val body = rememberMessageText(row.message, LocalContentColor.current, textBackground(row, background), isHidden = row.isHidden)
    val width = if (hugs) Modifier else Modifier.fillMaxWidth()
    val touches = width.messageLongPress(body.hasLinks, row.onLongPress, row.effect).then(modifier)
    val ink = Modifier.invisibleInk(row.effect, LocalContentColor.current)
    if (marksEffect) {
        WithEffectMarkerBeside(row.effect, touches) { FormattedMessageText(body, it.then(ink)) }
    } else {
        FormattedMessageText(body, touches.then(ink))
    }
}

/** The message with its reactions [gap] below it. */
@Composable
private fun WithReactions(row: StyledRow, gap: Dp, content: @Composable () -> Unit) = Column {
    content()
    if (!row.isDeleted) {
        ReactionCounts(row.message, row.currentUid, row.onInspect, Modifier.padding(top = gap))
    }
}

/** "Bookmarked", "Edited", and who has read it. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StatusLines(row: StyledRow) {
    if (row.isDeleted) return
    val lines = listOfNotNull(
        BOOKMARKED_LABEL.takeIf { row.isBookmarked },
        MessageEditing.EDITED_LABEL.takeIf { row.message.isEdited },
        row.statusText,
    )
    if (lines.isEmpty()) return
    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        lines.forEach {
            Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** A stripe of [width] along the side where lines start. */
private fun DrawScope.drawLeadingStripe(color: Color, width: Dp, radius: Dp = 0.dp) {
    val stripe = width.toPx()
    drawRoundRect(
        color,
        topLeft = Offset(if (layoutDirection == LayoutDirection.Rtl) size.width - stripe else 0f, 0f),
        size = Size(stripe, size.height),
        cornerRadius = CornerRadius(radius.toPx()),
    )
}

// Left Aligned

@Composable
private fun LeftAlignedRow(row: StyledRow) {
    val background = MaterialTheme.colorScheme.background.toRgb()
    // On every message, since only the first of a run shows the name.
    val bar = if (row.isDeleted) null else ThreadStyleColors.edge(row.sender.color, background).toColor()
    val isOverPhoto = LocalThreadSurface.current.isOverPhoto
    val backing = if (isOverPhoto) {
        Modifier
            .photoPanel(row, AccentBar, corner = 14.dp)
            .padding(start = LeftAlignedBarInset, end = 10.dp, top = 6.dp, bottom = 6.dp)
    } else {
        Modifier
            .drawBehind { if (bar != null) drawLeadingStripe(bar, AccentBar, radius = AccentBar / 2) }
            .padding(start = LeftAlignedBarInset)
    }
    Row(
        Modifier.fillMaxWidth().padding(top = if (row.startsRun) 8.dp else 0.dp),
        horizontalArrangement = Arrangement.spacedBy(LeftAlignedGutter),
    ) {
        if (row.startsRun) Avatar(row, LeftAlignedAvatar) else Spacer(Modifier.width(LeftAlignedAvatar))
        Column(
            row.menuTarget.weight(1f, fill = !isOverPhoto).then(backing),
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            if (row.startsRun) {
                Text(
                    row.sender.name,
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = nameColor(row, background),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            WithReactions(row, gap = 3.dp) {
                if (row.isText) {
                    BodyText(
                        row,
                        background,
                        if (row.startsRun) {
                            Modifier
                        } else {
                            // The name isn't shown on this row.
                            Modifier.semantics { contentDescription = "${row.sender.name}: ${row.text}" }
                        },
                        hugs = isOverPhoto,
                        marksEffect = true,
                    )
                } else {
                    NonTextContent(row, plainVoiceColors())
                }
            }
            StatusLines(row)
        }
    }
}

// Compact

@Composable
private fun CompactRow(row: StyledRow) {
    val nameColor = nameColor(row, MaterialTheme.colorScheme.background.toRgb())
    val textStyle = MaterialTheme.typography.bodySmall.copy(fontSize = 13.sp, lineHeight = 18.sp)
    val backing = if (LocalThreadSurface.current.isOverPhoto) {
        Modifier.photoPanel(row, AccentBar, corner = 10.dp).padding(start = 8.dp + AccentBar, end = 8.dp, top = 5.dp, bottom = 5.dp)
    } else {
        Modifier.padding(vertical = 1.dp)
    }
    Row(
        row.menuTarget.fillMaxWidth().then(backing),
        horizontalArrangement = Arrangement.spacedBy(CompactGutter),
    ) {
        Avatar(row, CompactAvatar)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            CompositionLocalProvider(LocalTextStyle provides textStyle) {
                if (!row.isText) CompactName(row, nameColor)
                WithReactions(row, gap = 2.dp) {
                    if (row.isText) {
                        CompactText(row, nameColor)
                    } else {
                        NonTextContent(row, plainVoiceColors(), compact = true)
                    }
                }
            }
            StatusLines(row)
        }
    }
}

/** Name and message on one line. Lists, aligned lines and big emoji go below the name. */
@Composable
private fun CompactText(row: StyledRow, nameColor: Color) {
    val background = textBackground(row, MaterialTheme.colorScheme.background.toRgb())
    val body = rememberMessageText(row.message, LocalContentColor.current, background, MessageTextSizes.COMPACT, row.isHidden)
    val modifier = Modifier.fillMaxWidth().messageLongPress(body.hasLinks, row.onLongPress, row.effect)
    val ink = Modifier.invisibleInk(row.effect, LocalContentColor.current)
    // The name stays readable above invisible ink.
    if (body.words.hasPlainLines && body.bigEmojiSize == null && row.effect?.isInk != true) {
        val prefix = remember(row.sender.name, nameColor) {
            buildAnnotatedString {
                withStyle(SpanStyle(color = nameColor, fontWeight = FontWeight.SemiBold)) { append(row.sender.name) }
                append("  ")
            }
        }
        WithEffectMarkerBeside(row.effect, modifier) { FormattedMessageText(body, it, prefix = prefix) }
    } else {
        Column(
            modifier.semantics(mergeDescendants = true) {},
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            CompactName(row, nameColor)
            WithEffectMarkerBeside(row.effect, Modifier) { FormattedMessageText(body, it.then(ink)) }
        }
    }
}

@Composable
private fun CompactName(row: StyledRow, color: Color) = Text(
    row.sender.name,
    fontWeight = FontWeight.SemiBold,
    color = color,
    maxLines = 1,
    overflow = TextOverflow.Ellipsis,
)

// Notes

/** A slight, stable tilt per message so the stack looks hand-placed. The same as on the iPhone. */
internal fun noteTilt(messageId: String): Float =
    floatArrayOf(-0.8f, 0.6f, -0.4f, 0.8f)[messageId.codePoints().sum() % 4]

@Composable
private fun NoteRow(row: StyledRow) {
    val scheme = MaterialTheme.colorScheme
    val plainCard = scheme.surfaceContainer.toRgb()
    val card = if (row.isDeleted) plainCard else ThreadStyleColors.noteCard(row.sender.color, plainCard)
    val edge = if (row.isDeleted) null else ThreadStyleColors.edge(row.sender.color, card).toColor()
    val isOverPhoto = LocalThreadSurface.current.isOverPhoto
    val cardScheme = remember(scheme, card, isOverPhoto) {
        // Over a photo the small print is already readable on every panel.
        if (isOverPhoto) {
            scheme
        } else {
            scheme.copy(onSurfaceVariant = scheme.onSurfaceVariant.toRgb().readableOn(card).toColor())
        }
    }
    val backing = if (isOverPhoto) {
        // No shadow: it would show through.
        Modifier.photoPanel(row, NoteEdge, corner = 16.dp)
    } else {
        Modifier
            .shadow(if (row.isDeleted) 0.dp else 3.dp, NoteShape, clip = false)
            .clip(NoteShape)
            .background(card.toColor())
            .drawBehind { if (edge != null) drawLeadingStripe(edge, NoteEdge) }
    }
    MaterialTheme(colorScheme = cardScheme) {
        WithEffectMarker(
            row.effect,
            row.onLongPress,
            Modifier
                .padding(horizontal = 4.dp)
                .rotate(if (row.isDeleted) 0f else noteTilt(row.message.id))
                .then(row.menuTarget),
        ) { paper ->
            Column(
                paper
                    .fillMaxWidth()
                    .then(backing)
                    .padding(start = 12.dp + NoteEdge, end = 12.dp, top = 12.dp, bottom = 12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    Modifier.semantics(mergeDescendants = true) {},
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Avatar(row, 24.dp)
                    Text(
                        row.sender.name,
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.SemiBold,
                        color = nameColor(row, card),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                }
                WithReactions(row, gap = 8.dp) {
                    if (row.isText) {
                        BodyText(row, card)
                    } else {
                        val voiceFill = ThreadStyleColors.voiceFill(card, scheme.background.toRgb())
                        NonTextContent(row, BubbleColors(voiceFill.toColor(), scheme.onSurface))
                    }
                }
                StatusLines(row)
            }
        }
    }
}

// Sticky Note

/** How wide the paper is, in dp. Has to match the iPhone, as the note's spot depends on it. */
internal fun stickyNoteWidth(message: Message, fontScale: Float): Float = when {
    message.isDeleted -> 210 * fontScale
    message.isVoice -> 240f
    message.game != null -> 280f
    message.hasAttachment -> {
        val width = message.gif?.width ?: message.width
        val height = message.gif?.height ?: message.height
        // A very narrow photo still leaves room for the sender's name.
        max(160f, ImageSizing.bubbleSize(width, height).width + StickyPadding.value * 2)
    }
    else -> {
        val words = MessageHelpers.formattedText(message)
        // Big emoji need more room than other short messages.
        val emojiWidth = if ((BigEmoji.count(words) ?: 0) > 1) 230 else 0
        max(StickyNote.textWidth(words.text, words.hasLargeText), emojiWidth) * fontScale
    }
}

@Composable
private fun StickyNoteRow(row: StyledRow) {
    val paper = if (row.isDeleted) StickyNote.deletedPaper else StickyNote.paper(row.message.id).color
    val accent = if (row.isDeleted) {
        BubbleColors(Color(0xFFCCCCCC), Color.Black)
    } else {
        BubbleColors(row.sender.color.toColor(), if (row.sender.color.prefersDarkText) Color.Black else Color.White)
    }
    val width = stickyNoteWidth(row.message, LocalDensity.current.fontScale)
    // Text and tombstone notes are at least square-ish; photos and voice fit their content.
    val minHeight = if (row.isDeleted || row.isText) min(width, 200f) * 0.75f else 0f
    // Paper is light in dark mode too, so everything on it uses its light colors.
    val isOverPhoto = LocalThreadSurface.current.isOverPhoto
    val paperScheme = remember(paper, isOverPhoto) {
        val caption = if (isOverPhoto) {
            Color.Black.copy(alpha = ThreadGlass.CAPTION_OPACITY.toFloat())
        } else {
            LightColors.onSurfaceVariant.toRgb().readableOn(ThreadStyleColors.paperShade(paper)).toColor()
        }
        LightColors.copy(onSurface = Color.Black, onSurfaceVariant = caption)
    }
    MaterialTheme(colorScheme = paperScheme) {
        CompositionLocalProvider(LocalContentColor provides Color.Black) {
            StickyNoteLayout(remember(row.message.id) { StickyNote.of(row.message.id) }, width.dp, minHeight.dp) {
                StickyPaper(row, paper, accent)
            }
        }
    }
}

@Composable
private fun StickyPaper(row: StyledRow, paper: RgbColor, accent: BubbleColors) {
    val shape = RoundedCornerShape(3.dp)
    val isOverPhoto = LocalThreadSurface.current.isOverPhoto
    val fill = remember(paper, isOverPhoto) { if (isOverPhoto) ThreadGlass.paper(paper) else paper }
    val body = rememberMessageText(row.message, Color.Black, fill, MessageTextSizes.HANDWRITING, row.isHidden)
    val backing = if (isOverPhoto) {
        // No shadow or shade: the first would show through, and the second make the text harder to read.
        Modifier.background(fill.toColor().copy(alpha = ThreadGlass.PAPER_OPACITY.toFloat()), shape)
    } else {
        Modifier
            .shadow(4.dp, shape, clip = false)
            .background(paper.toColor(), shape)
            .drawBehind {
                // The bottom edge lifts off the board a little.
                drawRect(
                    Brush.verticalGradient(
                        listOf(Color.Transparent, Color.Black.copy(alpha = ThreadStyleColors.PAPER_SHADE)),
                        startY = size.height / 2,
                    ),
                )
            }
    }
    WithEffectMarker(row.effect, row.onLongPress, row.menuTarget) { paperModifier ->
        Column(
            paperModifier
                .drawWithContent {
                    drawContent()
                    drawTape(accent.fill)
                }
                .then(backing)
                // Photos and voice messages handle their own touches; a deleted message has no menu.
                .then(if (row.isText) Modifier.messageLongPress(body.hasLinks, row.onLongPress, row.effect) else Modifier)
                .padding(StickyPadding),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            StickySender(row, accent)
            if (row.isText) {
                FormattedMessageText(
                    body,
                    Modifier.invisibleInk(row.effect, Color.Black),
                    style = TextStyle(
                        fontFamily = Handwriting,
                        // Bold already, so bold words only stand out when the others are lighter.
                        fontWeight = if (body.words.hasBold) FontWeight.Normal else FontWeight.Bold,
                        fontSize = 17.sp,
                        lineHeight = 23.sp,
                    ),
                )
            } else {
                val voiceFill = ThreadStyleColors.voiceFill(paper, LightColors.background.toRgb())
                // The paper is only as wide as the photo, the same as on the iPhone.
                NonTextContent(row, BubbleColors(voiceFill.toColor(), Color.Black), saveButton = SaveButtonPlacement.ON_TOP)
            }
            StickyFooter(row)
        }
    }
}

@Composable
private fun StickySender(row: StyledRow, accent: BubbleColors) = Row(
    horizontalArrangement = Arrangement.spacedBy(6.dp),
    verticalAlignment = Alignment.CenterVertically,
) {
    Avatar(row, 24.dp)
    Text(
        row.sender.name,
        style = MaterialTheme.typography.labelMedium,
        fontWeight = FontWeight.SemiBold,
        color = accent.text,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .background(accent.fill, CircleShape)
            .border(0.5.dp, Color.Black.copy(alpha = 0.12f), CircleShape)
            .padding(horizontal = 8.dp, vertical = 2.dp),
    )
}

/** At the bottom of the paper, however short the message is. */
@Composable
private fun ColumnScope.StickyFooter(row: StyledRow) {
    Spacer(Modifier.weight(1f))
    if (row.isDeleted) return
    Column {
        ReactionCounts(row.message, row.currentUid, row.onInspect, Modifier.padding(bottom = 8.dp))
        StatusLines(row)
    }
}

/** A strip in the sender's color that sticks out above the paper. */
private fun DrawScope.drawTape(color: Color) {
    val tape = Size(64.dp.toPx(), 16.dp.toPx())
    val topLeft = Offset((size.width - tape.width) / 2, -tape.height / 2)
    drawRect(color.copy(alpha = 0.9f), topLeft, tape)
    drawRect(Color.Black.copy(alpha = 0.12f), topLeft, tape, style = Stroke(0.5.dp.toPx()))
}

/** A full-width row holding one sticky note at its spot, with room for its turned corners. */
@Composable
private fun StickyNoteLayout(note: StickyNote, noteWidth: Dp, minHeight: Dp, content: @Composable () -> Unit) {
    Layout(content, Modifier.fillMaxWidth()) { measurables, constraints ->
        val room = constraints.maxWidth - (StickyNote.MAX_SIDE_OVERHANG * 2).dp.roundToPx()
        val width = noteWidth.roundToPx().coerceIn(0, max(0, room))
        val paper = measurables.single().measure(
            Constraints(minWidth = width, maxWidth = width, minHeight = minHeight.roundToPx()),
        )
        // The note's math is in dp.
        val size = StickyNote.Size(paper.width.toDp().value.toDouble(), paper.height.toDp().value.toDouble())
        val x = note.originX(size, constraints.maxWidth.toDp().value.toDouble()).dp.roundToPx()
        val y = note.overhang(size).height.dp.roundToPx()
        layout(constraints.maxWidth, paper.height + y * 2) {
            paper.placeRelativeWithLayer(x, y) { rotationZ = note.angle(size).toFloat() }
        }
    }
}
