package com.lightofdot.app

import com.lightofdot.app.core.Appearance
import com.lightofdot.app.core.Rgb
import com.lightofdot.app.core.ThemePalette
import com.lightofdot.app.core.contrastWith
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The tint and the texts have to be readable in the light and in the dark appearance. These measure the
 * colours the way WCAG 2 does; 4.5 to 1 is what it asks of text.
 */
class ThemeTest {

    private val palettes = listOf("light" to ThemePalette.Light, "dark" to ThemePalette.Dark)
    private val textMinimum = 4.5

    private fun surfaces(palette: ThemePalette) = listOf(
        "background" to palette.background,
        "surface" to palette.surface,
        "raised surface" to palette.surfaceHigh,
    )

    private fun assertReadable(what: String, colour: Rgb, on: Rgb, minimum: Double = textMinimum) {
        val contrast = colour.contrastWith(on)
        assertTrue("$what: $contrast is below $minimum", contrast >= minimum)
    }

    @Test
    fun contrastIsMeasuredTheWayWcagDoes() {
        assertEquals(21.0, Rgb.White.contrastWith(Rgb.Black), 0.001)
        assertEquals(21.0, Rgb.Black.contrastWith(Rgb.White), 0.001)
        assertEquals(1.0, Rgb.White.contrastWith(Rgb.White), 0.001)
        // The well-known borderline grey: just short of 4.5 on white.
        assertEquals(4.48, Rgb.hex("#777777").contrastWith(Rgb.White), 0.01)
    }

    @Test
    fun theTintReadsOnEverySurface() {
        for ((name, palette) in palettes) {
            for ((surface, colour) in surfaces(palette)) {
                assertReadable("$name: tint on $surface", palette.accent, colour)
            }
        }
    }

    @Test
    fun theLabelsOnFilledButtonsRead() {
        for ((name, palette) in palettes) {
            assertReadable("$name: Play", palette.onAccent, palette.accent)
            assertReadable("$name: Stop", palette.onQuietButton, palette.quietButton)
        }
    }

    @Test
    fun textReadsOnEverySurface() {
        for ((name, palette) in palettes) {
            for ((surface, colour) in surfaces(palette)) {
                assertReadable("$name: text on $surface", palette.text, colour, minimum = 7.0)
                assertReadable("$name: quieter text on $surface", palette.textDim(colour), colour)
            }
        }
    }

    @Test
    fun theDangerColourReadsWhereItIsWritten() {
        for ((name, palette) in palettes) {
            assertReadable("$name: on the page", palette.danger, palette.background)
            assertReadable("$name: on a panel", palette.danger, palette.surface)
        }
    }

    /** The flashing-lights notice is written in the warning colour on a wash of the same colour. */
    @Test
    fun theWarningColourReadsOnItsOwnWash() {
        for ((name, palette) in palettes) {
            val wash = Rgb.lerp(palette.background, palette.warning, 0.14)
            assertReadable("$name: the notice title", palette.warning, wash)
            assertReadable("$name: the notice detail", palette.textDim(wash), wash)
        }
    }

    /** What is written on the stage takes the dark colours, and the stage is dark in both appearances. */
    @Test
    fun theStageIsReadableInBothAppearances() {
        for ((name, palette) in palettes) {
            assertReadable("$name: tint on the stage", ThemePalette.Dark.accent, palette.stage)
            assertReadable(
                "$name: quieter text on the stage",
                ThemePalette.Dark.textDim(palette.stage),
                palette.stage,
            )
        }
    }

    @Test
    fun appearanceIsKeptAsAPlainWord() {
        assertEquals(listOf("system", "light", "dark"), Appearance.entries.map { it.key })
        for (appearance in Appearance.entries) {
            assertEquals(appearance, Appearance.fromKey(appearance.key))
        }
    }

    @Test
    fun anUnknownWordCountsAsFollowingTheDevice() {
        assertEquals(Appearance.SYSTEM, Appearance.fromKey(null))
        assertEquals(Appearance.SYSTEM, Appearance.fromKey("sepia"))
    }

    @Test
    fun onlySystemAsksTheDevice() {
        assertTrue(Appearance.SYSTEM.isDark(deviceIsDark = true))
        assertFalse(Appearance.SYSTEM.isDark(deviceIsDark = false))
        assertFalse(Appearance.LIGHT.isDark(deviceIsDark = true))
        assertTrue(Appearance.DARK.isDark(deviceIsDark = false))
    }
}
