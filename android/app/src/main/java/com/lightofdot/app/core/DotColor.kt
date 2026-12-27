package com.lightofdot.app.core

import kotlin.math.floor
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/** An sRGB colour with each channel in 0..1. */
data class Rgb(val r: Double, val g: Double, val b: Double) {
    companion object {
        val Black = Rgb(0.0, 0.0, 0.0)
        val White = Rgb(1.0, 1.0, 1.0)

        /** Parses `#RRGGBB`. */
        fun hex(value: String): Rgb {
            val digits = value.removePrefix("#")
            require(digits.length == 6) { "Expected #RRGGBB but got $value" }
            val number = digits.toInt(16)
            return Rgb(
                r = ((number shr 16) and 0xFF) / 255.0,
                g = ((number shr 8) and 0xFF) / 255.0,
                b = (number and 0xFF) / 255.0,
            )
        }

        /** Straight-line blend in sRGB; [fraction] 0 gives [from], 1 gives [to]. */
        fun lerp(from: Rgb, to: Rgb, fraction: Double): Rgb {
            val f = fraction.coerceIn(0.0, 1.0)
            return Rgb(
                r = from.r + (to.r - from.r) * f,
                g = from.g + (to.g - from.g) * f,
                b = from.b + (to.b - from.b) * f,
            )
        }
    }
}

/** A point in the CIE 1931 xy colour space, which is how the Hue Bridge takes colours. */
data class XyPoint(val x: Double, val y: Double)

object DotColor {
    /** D65 white, used when a colour has no light in it at all. */
    val WhitePoint = XyPoint(0.3127, 0.3290)

    /** Converts an sRGB colour to CIE xy, rounded to four decimals. The bridge clamps to each lamp's gamut. */
    fun toXy(color: Rgb): XyPoint {
        val r = linear(color.r)
        val g = linear(color.g)
        val b = linear(color.b)
        val x = 0.4124 * r + 0.3576 * g + 0.1805 * b
        val y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        val z = 0.0193 * r + 0.1192 * g + 0.9505 * b
        val sum = x + y + z
        if (sum <= 0.0) return WhitePoint
        return XyPoint(round4(x / sum), round4(y / sum))
    }

    /**
     * Picks a colour temperature for lamps that only do shades of white: bluish colours land on the cool end
     * ([mirekMin]) and reddish colours on the warm end ([mirekMax]).
     */
    fun toMirek(color: Rgb, mirekMin: Int, mirekMax: Int): Int {
        val warmth = ((color.r - color.b + 1.0) / 2.0).coerceIn(0.0, 1.0)
        return (mirekMin + (mirekMax - mirekMin) * warmth).roundToInt()
    }

    /**
     * Reads a palette as a closed loop: `palette[i]` sits at `t = i / n`, colours in between are blended in
     * sRGB, and [t] wraps around modulo 1 (so 1.25 is the same as 0.25, and -0.25 the same as 0.75).
     */
    fun samplePalette(palette: List<Rgb>, t: Double): Rgb {
        require(palette.isNotEmpty()) { "A palette needs at least one colour" }
        val n = palette.size
        if (n == 1) return palette[0]
        val wrapped = t - floor(t)
        val position = wrapped * n
        val index = floor(position).toInt().coerceIn(0, n - 1)
        val fraction = position - index
        return Rgb.lerp(palette[index], palette[(index + 1) % n], fraction)
    }

    /**
     * A colour from hue, saturation and value, each 0..1. The hue wraps around, so 1.0 is red again, like 0.0.
     */
    fun hsv(h: Double, s: Double, v: Double): Rgb {
        val hue = if (h.isFinite()) h - floor(h) else 0.0
        val saturation = if (s.isFinite()) s.coerceIn(0.0, 1.0) else 0.0
        val value = if (v.isFinite()) v.coerceIn(0.0, 1.0) else 0.0
        val scaled = hue * 6.0
        val sector = floor(scaled).toInt() % 6
        val fraction = scaled - floor(scaled)
        val p = value * (1.0 - saturation)
        val q = value * (1.0 - saturation * fraction)
        val t = value * (1.0 - saturation * (1.0 - fraction))
        return when (sector) {
            0 -> Rgb(value, t, p)
            1 -> Rgb(q, value, p)
            2 -> Rgb(p, value, t)
            3 -> Rgb(p, q, value)
            4 -> Rgb(t, p, value)
            else -> Rgb(value, p, q)
        }
    }

    private fun linear(channel: Double): Double {
        val v = channel.coerceIn(0.0, 1.0)
        return if (v > 0.04045) ((v + 0.055) / 1.055).pow(2.4) else v / 12.92
    }

    private fun round4(value: Double): Double = (value * 10_000.0).roundToLong() / 10_000.0
}
