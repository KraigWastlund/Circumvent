package com.ktw.circumvent.util

/**
 * See-through fills for messages over a chat's background photo. Every fill is moved toward white
 * (under dark text) or black (under light text) just far enough that the text stays readable
 * (4.5:1) over any photo, whatever is behind it. The same as ThreadGlass on the iPhone.
 */
object ThreadGlass {
    /** High, so a bubble is recognizably in its sender's color: see-through fills have to change more. */
    const val BUBBLE_OPACITY = 0.9
    const val PAPER_OPACITY = 0.75
    const val PANEL_OPACITY = 0.62

    /** The bar behind the message box: just enough to set it apart from the messages. */
    const val BAR_OPACITY = 0.25

    /** The message box and the buttons next to it, which are on that bar. */
    const val COMPOSER_OPACITY = 0.8

    /** How much the photo is darkened in dark mode. */
    const val DARK_MODE_DIMMING = 0.2

    /** Small print, as an opacity of black or white text. */
    const val CAPTION_OPACITY = 0.8

    private const val MIN_CONTRAST = 4.5
    private val black = RgbColor(0, 0, 0)
    private val white = RgbColor(255, 255, 255)

    /**
     * The color to draw at [opacity] under black ([darkText]) or white text. The worst photo is a
     * black one under dark text, and a white one, darkened by [dimming], under light text.
     */
    fun readableFill(
        color: RgbColor,
        darkText: Boolean,
        opacity: Double,
        textOpacity: Double = CAPTION_OPACITY,
        dimming: Double = 0.0,
    ): RgbColor {
        val photo = if (darkText) black else white.mixedWith(black, dimming)
        val target = if (darkText) white else black
        return (0 until 20).asSequence()
            .map { color.mixedWith(target, it / 20.0) }
            .firstOrNull { textContrast(it, opacity, photo, darkText, textOpacity) >= MIN_CONTRAST }
            ?: target
    }

    /** Contrast of black or white text at [textOpacity] on a see-through fill over [photo]. */
    fun textContrast(
        fill: RgbColor,
        opacity: Double,
        photo: RgbColor,
        darkText: Boolean,
        textOpacity: Double,
    ): Double {
        val seen = photo.mixedWith(fill, opacity)
        return seen.mixedWith(if (darkText) black else white, textOpacity).contrastWith(seen)
    }

    /** A bubble in the sender's color, whose text is fully opaque. */
    fun bubble(color: RgbColor): RgbColor =
        readableFill(color, color.prefersDarkText, BUBBLE_OPACITY, textOpacity = 1.0)

    /** Behind black text in light mode ([dark] false) and white text in dark mode. */
    fun panel(base: RgbColor, dark: Boolean): RgbColor =
        readableFill(base, darkText = !dark, PANEL_OPACITY, dimming = if (dark) DARK_MODE_DIMMING else 0.0)

    /** Sticky note paper, which always has black writing. */
    fun paper(color: RgbColor): RgbColor = readableFill(color, darkText = true, PAPER_OPACITY)
}
