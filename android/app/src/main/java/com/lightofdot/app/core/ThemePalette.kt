package com.lightofdot.app.core

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** Whether the app looks light, dark, or the way the device does. Chosen in Settings. */
enum class Appearance(val key: String) {
    /** Follows the device. */
    SYSTEM("system"),
    LIGHT("light"),
    DARK("dark");

    /** Whether the dark colours are used, given what the device itself is set to. */
    fun isDark(deviceIsDark: Boolean): Boolean = when (this) {
        SYSTEM -> deviceIsDark
        LIGHT -> false
        DARK -> true
    }

    companion object {
        /** Anything but the three words counts as following the device. */
        fun fromKey(key: String?): Appearance = entries.firstOrNull { it.key == key } ?: SYSTEM
    }
}

/** The colours of one appearance, as plain numbers so that tests can measure them. */
data class ThemePalette(
    /** The page. */
    val background: Rgb,
    /** Cards and panels on the page. */
    val surface: Rgb,
    /** Controls that sit on a card. */
    val surfaceHigh: Rgb,
    /** What the lights are previewed on. Lights glow on dark, so it is dark in both appearances. */
    val stage: Rgb,
    val text: Rgb,
    /** How strongly quieter text is drawn, as a share of [text]. */
    val textDimAlpha: Double,
    /** The tint: links, symbols, switches, what is selected, and the fill of the main button. */
    val accent: Rgb,
    /** The label on something filled with the tint. */
    val onAccent: Rgb,
    val danger: Rgb,
    /** A caution about what a show does, such as flashing. Not the tint: a caution must not look like a link. */
    val warning: Rgb,
    /** The thin line around a card that is not selected. */
    val outline: Rgb,
    /** The fill of the Stop button, and its label. */
    val quietButton: Rgb,
    val onQuietButton: Rgb,
) {
    /** Quieter text as it comes out on [backdrop]. */
    fun textDim(backdrop: Rgb): Rgb = Rgb.lerp(backdrop, text, textDimAlpha)

    companion object {
        val Dark = ThemePalette(
            background = Rgb.hex("#0B0D17"),
            surface = Rgb.hex("#151826"),
            surfaceHigh = Rgb.hex("#222638"),
            stage = Rgb.hex("#07080F"),
            text = Rgb.White,
            textDimAlpha = 0.7,
            accent = Rgb.hex("#8C9EFF"),
            onAccent = Rgb.hex("#0B0D2B"),
            danger = Rgb.hex("#FF8A80"),
            warning = Rgb.hex("#FF8A65"),
            outline = Rgb.hex("#151826"),
            quietButton = Rgb.hex("#222638"),
            onQuietButton = Rgb.White,
        )

        val Light = ThemePalette(
            background = Rgb.hex("#F3F4FA"),
            surface = Rgb.hex("#FFFFFF"),
            surfaceHigh = Rgb.hex("#E9EBF5"),
            stage = Rgb.hex("#0B0D17"),
            text = Rgb.hex("#12142A"),
            textDimAlpha = 0.66,
            accent = Rgb.hex("#3D4ED8"),
            onAccent = Rgb.White,
            danger = Rgb.hex("#B3261E"),
            warning = Rgb.hex("#A8340E"),
            outline = Rgb.hex("#DFE2EE"),
            quietButton = Rgb.hex("#12142A"),
            onQuietButton = Rgb.hex("#F3F4FA"),
        )

        fun of(dark: Boolean): ThemePalette = if (dark) Dark else Light
    }
}

/** Relative luminance as WCAG 2 defines it. */
val Rgb.luminance: Double
    get() {
        fun linear(c: Double) = if (c <= 0.04045) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

/** The WCAG 2 contrast ratio between two colours, from 1 (the same) to 21 (black on white). */
fun Rgb.contrastWith(other: Rgb): Double {
    val lighter = max(luminance, other.luminance)
    val darker = min(luminance, other.luminance)
    return (lighter + 0.05) / (darker + 0.05)
}
