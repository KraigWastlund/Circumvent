package com.ktw.circumvent.ui

import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.withTransform
import com.ktw.circumvent.model.Gem
import com.ktw.circumvent.model.GemAction
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** Every color also has a shape of its own, for people who can't tell the colors apart. */
internal enum class GemLook(val spoken: String, val light: Color, val base: Color, val edge: Color) {
    CIRCLE("Red circle", Color(0xFFFF8A80), Color(0xFFE53935), Color(0xFF8E1512)),
    HEXAGON("Orange hexagon", Color(0xFFFFCC80), Color(0xFFFB8C00), Color(0xFF9A4F00)),
    STAR("Yellow star", Color(0xFFFFF59D), Color(0xFFFDD835), Color(0xFF9A7B00)),
    TRIANGLE("Green triangle", Color(0xFFA5E8A8), Color(0xFF43A047), Color(0xFF1B5E20)),
    SQUARE("Blue square", Color(0xFF90CAF9), Color(0xFF1E88E5), Color(0xFF0D3C78)),
    DIAMOND("Purple diamond", Color(0xFFE1A6EE), Color(0xFF9C27B0), Color(0xFF4A0E5C)),
}

/** For TalkBack: "Red circle, clears its row". */
internal val Gem.spoken: String
    get() = when (action) {
        GemAction.PLAIN -> GemLook.entries[color].spoken
        GemAction.CLEARS_ROW -> "${GemLook.entries[color].spoken}, clears its row"
        GemAction.CLEARS_COLUMN -> "${GemLook.entries[color].spoken}, clears its column"
        GemAction.BOMB -> "${GemLook.entries[color].spoken}, bomb"
        GemAction.COLOR_BOMB -> "Color bomb"
    }

/** Draws gems for one size of cell. The outlines are made once, as all of them are drawn for every frame. */
internal class GemPainter(cell: Float) {
    private val radius = cell * 0.41f
    private val outline = Stroke(cell * 0.05f, join = StrokeJoin.Round)
    private val shapes = GemLook.entries.map(::shape)
    private val fills = GemLook.entries.map {
        Brush.verticalGradient(listOf(it.light, it.base), startY = -radius, endY = radius * 0.7f)
    }
    private val stripe = radius * 0.2f
    private val shine = Brush.verticalGradient(
        listOf(Color.White.copy(alpha = 0.55f), Color.White.copy(alpha = 0f)), startY = -radius * 0.8f, endY = 0f,
    )
    private val bombFill = Brush.radialGradient(listOf(Color(0xFF5B5470), Color(0xFF17131F)), Offset.Zero, radius)

    fun DrawScope.gem(gem: Gem, center: Offset, scale: Float = 1f, alpha: Float = 1f) {
        if (scale <= 0f || alpha <= 0f) return
        withTransform({
            translate(center.x, center.y)
            scale(scale, scale, Offset.Zero)
        }) {
            if (gem == Gem.COLOR_BOMB) colorBomb(alpha) else colored(gem, alpha)
        }
    }

    private fun DrawScope.colored(gem: Gem, alpha: Float) {
        val look = GemLook.entries[gem.color]
        val shape = shapes[gem.color]
        drawPath(shape, fills[gem.color], alpha)
        when (gem.action) {
            GemAction.CLEARS_ROW, GemAction.CLEARS_COLUMN -> clipPath(shape) {
                for (line in -1..1) {
                    val at = line * stripe * 2.4f
                    val isRow = gem.action == GemAction.CLEARS_ROW
                    drawRect(
                        Color.White,
                        topLeft = if (isRow) Offset(-radius, at - stripe / 2) else Offset(at - stripe / 2, -radius),
                        size = if (isRow) Size(radius * 2, stripe) else Size(stripe, radius * 2),
                        alpha = alpha * 0.9f,
                    )
                }
            }
            GemAction.BOMB -> {
                drawCircle(Color.White, radius * 0.5f, Offset.Zero, alpha)
                drawCircle(Color(0xFF17131F), radius * 0.38f, Offset.Zero, alpha)
                drawCircle(Color.White, radius * 0.13f, Offset.Zero, alpha)
            }
            else -> clipPath(shape) { drawCircle(shine, radius * 0.75f, Offset(0f, -radius * 0.35f), alpha) }
        }
        drawPath(shape, look.edge, alpha, outline)
    }

    /** Dark, with a dot of every color. */
    private fun DrawScope.colorBomb(alpha: Float) {
        drawCircle(bombFill, radius, Offset.Zero, alpha)
        GemLook.entries.forEachIndexed { index, look ->
            drawCircle(look.base, radius * 0.2f, around(index * 60.0, radius * 0.6f), alpha)
        }
        drawCircle(Color.White, radius * 0.2f, Offset.Zero, alpha)
        drawCircle(Color.White, radius, Offset.Zero, alpha, outline)
    }

    private fun shape(look: GemLook): Path = when (look) {
        GemLook.CIRCLE -> Path().apply { addOval(Rect(Offset.Zero, radius * 0.95f)) }
        GemLook.SQUARE -> Path().apply {
            addRoundRect(RoundRect(Rect(Offset.Zero, radius * 0.85f), CornerRadius(radius * 0.22f)))
        }
        GemLook.HEXAGON -> polygon(List(6) { around(it * 60.0 + 30, radius) })
        GemLook.DIAMOND -> polygon(listOf(Offset(0f, -radius * 1.08f), Offset(radius * 0.82f, 0f), Offset(0f, radius * 1.08f), Offset(-radius * 0.82f, 0f)))
        GemLook.TRIANGLE -> polygon(listOf(Offset(0f, -radius), Offset(radius * 1.05f, radius * 0.85f), Offset(-radius * 1.05f, radius * 0.85f)))
        GemLook.STAR -> polygon(List(10) { around(it * 36.0, if (it % 2 == 0) radius * 1.08f else radius * 0.52f) })
    }

    /** Clockwise from the top. */
    private fun around(degrees: Double, distance: Float): Offset {
        val angle = degrees * PI / 180
        return Offset((sin(angle) * distance).toFloat(), (-cos(angle) * distance).toFloat())
    }

    private fun polygon(corners: List<Offset>) = Path().apply {
        corners.forEachIndexed { index, corner -> if (index == 0) moveTo(corner.x, corner.y) else lineTo(corner.x, corner.y) }
        close()
    }
}
