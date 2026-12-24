package com.ktw.circumvent.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.os.Build
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.Layout
import android.text.Spanned
import android.text.TextPaint
import android.text.TextWatcher
import android.text.style.AlignmentSpan
import android.text.style.CharacterStyle
import android.text.style.MetricAffectingSpan
import android.text.style.ParagraphStyle
import android.text.style.SuggestionSpan
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.viewinterop.AndroidView
import com.ktw.circumvent.util.FormatRun
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.LineFormat
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.TextFormat
import kotlin.math.ceil

/** The words of [editor] with their formatting. Opens with the keyboard up. */
@Composable
internal fun FormattedTextField(editor: FormattedTextEditor, modifier: Modifier = Modifier) {
    val scheme = MaterialTheme.colorScheme
    val colors = FormattedEditText.Colors(
        text = scheme.onBackground.toArgb(),
        hint = scheme.onSurfaceVariant.toArgb(),
        accent = scheme.primary.toArgb(),
        background = scheme.background.toRgb(),
    )
    key(editor) {
        AndroidView(
            factory = { context -> FormattedEditText(context).apply { attach(editor, colors) } },
            modifier = modifier,
            onRelease = { it.detach() },
            update = { it.show(colors) },
        )
    }
}

/**
 * Android's own text field, because Compose's can't show lists and centered lines while editing.
 * Every change goes to the [FormattedTextEditor], and what is shown is made from that.
 */
@SuppressLint("AppCompatCustomView", "ViewConstructor")
internal class FormattedEditText(context: Context) : EditText(context) {
    data class Colors(val text: Int, val hint: Int, val accent: Int, val background: RgbColor)

    // Null while the superclass is being constructed, which already calls some of the functions below.
    private var editor: FormattedTextEditor? = null
    private var colors: Colors? = null

    /** The text is being changed to match the editor, not by the user. */
    private var isShowingEditor = false
    private val markerPaint = TextPaint(Paint.ANTI_ALIAS_FLAG)
    private var changeStart = 0
    private var changeRemoved = 0
    private var changeAdded = 0

    fun attach(editor: FormattedTextEditor, colors: Colors) {
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or
            InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or InputType.TYPE_TEXT_FLAG_AUTO_CORRECT
        // Landscape keyboards would otherwise cover the screen with a text box without formatting.
        imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_FLAG_NO_FULLSCREEN
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
        background = null
        hint = "Message"
        // The editor outlives this view, for example when the phone is turned.
        isSaveEnabled = false
        filters = arrayOf(InputFilter { source, start, end, _, from, to -> filterReturn(source, start, end, from, to) })
        addTextChangedListener(watcher)
        this.editor = editor
        editor.onChanged = ::showEditor
        show(colors)
        showEditor()
        requestFocus()
    }

    fun detach() {
        // A new view may already have taken over.
        if (editor?.onChanged == ::showEditor) editor?.onChanged = null
        editor = null
    }

    fun show(colors: Colors) {
        if (colors == this.colors) return
        this.colors = colors
        setTextColor(colors.text)
        setHintTextColor(colors.hint)
        highlightColor = Color.argb(80, Color.red(colors.accent), Color.green(colors.accent), Color.blue(colors.accent))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            textCursorDrawable = textCursorDrawable?.mutate()?.apply { setTint(colors.accent) }
        }
        text.getSpans(0, text.length, FormatSpan::class.java).forEach(text::removeSpan)
        showFormatting()
    }

    // Changes by the user

    private val watcher = object : TextWatcher {
        override fun beforeTextChanged(text: CharSequence, start: Int, count: Int, after: Int) = Unit

        override fun onTextChanged(text: CharSequence, start: Int, before: Int, count: Int) {
            changeStart = start
            changeRemoved = before
            changeAdded = count
        }

        override fun afterTextChanged(text: Editable) {
            val editor = editor ?: return
            if (isShowingEditor) return
            editor.onReplaced(changeStart, changeRemoved, text.substring(changeStart, changeStart + changeAdded))
            // A safety net: the words always are what is on screen.
            val known = editor.text.text
            if (!known.contentEquals(text)) editor.onReplaced(0, known.length, text.toString())
            editor.select(selectionStart, selectionEnd)
            showFormatting()
        }
    }

    override fun onSelectionChanged(selStart: Int, selEnd: Int) {
        super.onSelectionChanged(selStart, selEnd)
        val editor = editor ?: return
        // In the middle of a change the positions belong to words the editor doesn't have yet.
        if (isShowingEditor || !editor.text.text.contentEquals(text)) return
        if (selStart >= 0 && selEnd >= 0) editor.select(selStart, selEnd)
    }

    /** Return on an empty list item ends the list instead of adding a line. */
    private fun filterReturn(source: CharSequence, start: Int, end: Int, from: Int, to: Int): CharSequence? {
        val isReturn = end - start == 1 && source[start] == '\n' && from == to
        if (isShowingEditor || !isReturn || editor?.endList(from, onlyIfEmpty = true) != true) return null
        resetKeyboard()
        return ""
    }

    /** Delete at the start of a list item removes its bullet or number. */
    private fun deleteMarker(): Boolean {
        if (selectionStart != selectionEnd || editor?.endList(selectionStart, onlyIfEmpty = false) != true) return false
        resetKeyboard()
        return true
    }

    /** The keyboard expects its Return or Delete to have changed the text. */
    private fun resetKeyboard() {
        post { keyboard.restartInput(this) }
    }

    private val keyboard: InputMethodManager
        get() = context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
        val connection = super.onCreateInputConnection(outAttrs) ?: return null
        return object : InputConnectionWrapper(connection, true) {
            override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean =
                (beforeLength == 1 && afterLength == 0 && deleteMarker()) ||
                    super.deleteSurroundingText(beforeLength, afterLength)

            override fun deleteSurroundingTextInCodePoints(beforeLength: Int, afterLength: Int): Boolean =
                (beforeLength == 1 && afterLength == 0 && deleteMarker()) ||
                    super.deleteSurroundingTextInCodePoints(beforeLength, afterLength)
        }
    }

    /** Also gets the Delete key of many on-screen keyboards. */
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean =
        (keyCode == KeyEvent.KEYCODE_DEL && event.hasNoModifiers() && deleteMarker()) || super.onKeyDown(keyCode, event)

    override fun onKeyShortcut(keyCode: Int, event: KeyEvent): Boolean {
        val editor = editor ?: return super.onKeyShortcut(keyCode, event)
        val withShift = event.hasModifiers(KeyEvent.META_CTRL_ON or KeyEvent.META_SHIFT_ON)
        val isPlain = event.hasModifiers(KeyEvent.META_CTRL_ON)
        when {
            isPlain && keyCode == KeyEvent.KEYCODE_B -> editor.toggleBold()
            isPlain && keyCode == KeyEvent.KEYCODE_I -> editor.toggleItalic()
            isPlain && keyCode == KeyEvent.KEYCODE_U -> editor.toggleUnderline()
            isPlain && keyCode == KeyEvent.KEYCODE_Z -> editor.undo()
            isPlain && keyCode == KeyEvent.KEYCODE_Y || withShift && keyCode == KeyEvent.KEYCODE_Z -> editor.redo()
            else -> return super.onKeyShortcut(keyCode, event)
        }
        return true
    }

    /** Android's own undo doesn't know about formatting, and its paste would bring in styles of other apps. */
    override fun onTextContextMenuItem(id: Int): Boolean {
        when (id) {
            android.R.id.undo -> editor?.undo()
            android.R.id.redo -> editor?.redo()
            android.R.id.paste -> return super.onTextContextMenuItem(android.R.id.pasteAsPlainText)
            else -> return super.onTextContextMenuItem(id)
        }
        return true
    }

    /** When the screen opens, and after the color picker. */
    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus)
        if (hasWindowFocus) showKeyboard()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        showKeyboard()
    }

    private fun showKeyboard() {
        post {
            if (hasWindowFocus() && (isFocused || requestFocus())) keyboard.showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    // Showing the editor's text

    /** After an undo or a formatting button. */
    private fun showEditor() {
        val editor = editor ?: return
        val old = text.toString()
        val new = editor.text.text
        if (old != new) {
            isShowingEditor = true
            val start = old.commonPrefixWith(new).length
            val shared = old.substring(start).commonSuffixWith(new.substring(start)).length
            // Whatever the keyboard was still composing is no longer there.
            clearComposingText()
            text.replace(start, old.length - shared, new.substring(start, new.length - shared))
            isShowingEditor = false
            resetKeyboard()
        }
        if (selectionStart != editor.selectionStart || selectionEnd != editor.selectionEnd) {
            isShowingEditor = true
            setSelection(editor.selectionStart, editor.selectionEnd)
            isShowingEditor = false
        }
        showFormatting()
    }

    /** Changes only what looks wrong, so normal typing isn't disturbed. */
    private fun showFormatting() {
        val shown = editor?.text ?: return
        val background = colors?.background ?: return
        val text = text
        if (!shown.text.contentEquals(text)) return
        removeForeignStyles(text)

        val wanted = shown.formatRuns.filter { it.format != TextFormat.plain }.associateBy { it.start }.toMutableMap()
        text.getSpans(0, text.length, FormatSpan::class.java).forEach { span ->
            val start = text.getSpanStart(span)
            if (wanted[start] == FormatRun(start, text.getSpanEnd(span), span.format)) {
                wanted.remove(start)
            } else {
                text.removeSpan(span)
            }
        }
        wanted.values.forEach {
            text.setSpan(FormatSpan(it.format, background, context), it.start, it.end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        showLines(shown, text)
        // The bullets and numbers.
        invalidate()
    }

    private fun showLines(shown: FormattedText, text: Editable) {
        val lines = shown.formattedLines
        text.getSpans(0, text.length, LineSpan::class.java).forEach(text::removeSpan)
        if (lines.any { it.format.alignment != LineFormat.Alignment.LEFT }) {
            lines.forEach { line ->
                // The line break belongs to the line it ends.
                val end = minOf(line.end + 1, text.length)
                if (line.start < end) {
                    text.setSpan(LineSpan(line.format.alignment), line.start, end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                }
            }
        }
        // An empty last line has no characters that a span could be on.
        val gravity = Gravity.TOP or when (lines.last().format.alignment) {
            LineFormat.Alignment.LEFT -> Gravity.START
            LineFormat.Alignment.CENTER -> Gravity.CENTER_HORIZONTAL
            LineFormat.Alignment.RIGHT -> Gravity.END
        }
        if (gravity != this.gravity) this.gravity = gravity

        // Bullets are drawn beside the text, which makes room for them. Not an indent of just those
        // lines: an empty last line can't have one either.
        markerPaint.set(paint)
        val widest = lines.maxOf { line -> line.marker?.let(markerPaint::measureText) ?: 0f }
        val side = dp(16)
        val left = if (widest > 0) maxOf(dp(40), side + ceil(widest).toInt() + dp(MARKER_GAP)) else side
        if (left != paddingLeft || paddingRight != side) setPadding(left, dp(8), side, dp(16))
    }

    /** From pasted or dropped text. What the keyboard marks while composing a word stays. */
    private fun removeForeignStyles(text: Editable) {
        (text.getSpans(0, text.length, CharacterStyle::class.java).asSequence() +
            text.getSpans(0, text.length, ParagraphStyle::class.java))
            .filter { it !is FormatSpan && it !is LineSpan && it !is SuggestionSpan }
            .filter { text.getSpanFlags(it) and Spanned.SPAN_COMPOSING == 0 }
            .forEach(text::removeSpan)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val lines = editor?.text?.formattedLines ?: return
        val layout = layout ?: return
        if (lines.last().end != layout.text.length) return
        markerPaint.set(paint)
        markerPaint.color = currentTextColor
        lines.forEach { line ->
            val marker = line.marker ?: return@forEach
            val row = layout.getLineForOffset(line.start)
            val x = compoundPaddingLeft + layout.getLineLeft(row) - dp(MARKER_GAP) - markerPaint.measureText(marker)
            canvas.drawText(marker, x, (extendedPaddingTop + layout.getLineBaseline(row)).toFloat(), markerPaint)
        }
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    private companion object {
        const val MARKER_GAP = 7
    }
}

/** All the formatting of one run of characters, looking as in a message bubble. */
private class FormatSpan(val format: TextFormat, background: RgbColor, context: Context) : MetricAffectingSpan() {
    private val color = formattedTextColor(format, background)?.toColor()?.toArgb()
    private val textSize = when (format.size) {
        TextFormat.Size.SMALL -> MessageTextSizes.BODY.small
        TextFormat.Size.NORMAL -> null
        TextFormat.Size.LARGE -> MessageTextSizes.BODY.large
    }?.let { TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, it.value, context.resources.displayMetrics) }

    override fun updateMeasureState(paint: TextPaint) {
        textSize?.let { paint.textSize = it }
        val style = (if (format.bold) Typeface.BOLD else 0) or (if (format.italic) Typeface.ITALIC else 0)
        if (style != 0) {
            val typeface = Typeface.create(paint.typeface, style)
            paint.typeface = typeface
            // For fonts without their own bold or italic letters.
            val missing = style and typeface.style.inv()
            if (missing and Typeface.BOLD != 0) paint.isFakeBoldText = true
            if (missing and Typeface.ITALIC != 0) paint.textSkewX = -0.25f
        }
    }

    override fun updateDrawState(paint: TextPaint) {
        updateMeasureState(paint)
        color?.let { paint.color = it }
        format.highlight?.let { paint.bgColor = it.color.toColor().toArgb() }
        // Never off: the keyboard underlines the word it is composing.
        if (format.underline) paint.isUnderlineText = true
        if (format.strikethrough) paint.isStrikeThruText = true
    }
}

private class LineSpan(alignment: LineFormat.Alignment) : AlignmentSpan.Standard(
    when (alignment) {
        LineFormat.Alignment.LEFT -> Layout.Alignment.ALIGN_NORMAL
        LineFormat.Alignment.CENTER -> Layout.Alignment.ALIGN_CENTER
        LineFormat.Alignment.RIGHT -> Layout.Alignment.ALIGN_OPPOSITE
    },
)
