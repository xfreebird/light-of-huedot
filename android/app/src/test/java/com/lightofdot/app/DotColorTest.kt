package com.lightofdot.app

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.core.Rgb
import com.lightofdot.app.hue.normaliseHost
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DotColorTest {

    @Test
    fun whiteMapsToTheWhitePoint() {
        val xy = DotColor.toXy(Rgb.White)
        assertEquals(0.3127, xy.x, 0.001)
        assertEquals(0.3290, xy.y, 0.001)
    }

    @Test
    fun pureRedMapsToTheRedPrimary() {
        val xy = DotColor.toXy(Rgb(1.0, 0.0, 0.0))
        assertEquals(0.64, xy.x, 0.001)
        assertEquals(0.33, xy.y, 0.001)
    }

    @Test
    fun blackFallsBackToTheWhitePoint() {
        assertEquals(DotColor.WhitePoint, DotColor.toXy(Rgb.Black))
    }

    @Test
    fun xyIsRoundedToFourDecimals() {
        val xy = DotColor.toXy(Rgb.hex("#7C4DFF"))
        assertEquals(xy.x, Math.round(xy.x * 10_000.0) / 10_000.0, 0.0)
        assertEquals(xy.y, Math.round(xy.y * 10_000.0) / 10_000.0, 0.0)
    }

    @Test
    fun hexIsParsedPerChannel() {
        val color = Rgb.hex("#FF8000")
        assertEquals(1.0, color.r, 1e-9)
        assertEquals(128 / 255.0, color.g, 1e-9)
        assertEquals(0.0, color.b, 1e-9)
    }

    @Test
    fun paletteStartsAtItsFirstColourAndWrapsAround() {
        val palette = listOf(Rgb(1.0, 0.0, 0.0), Rgb(0.0, 1.0, 0.0), Rgb(0.0, 0.0, 1.0), Rgb(1.0, 1.0, 1.0))
        assertEquals(palette[0], DotColor.samplePalette(palette, 0.0))
        assertEquals(palette[0], DotColor.samplePalette(palette, 1.0))
        assertEquals(palette[1], DotColor.samplePalette(palette, 0.25))
        assertEquals(DotColor.samplePalette(palette, 0.25), DotColor.samplePalette(palette, 1.25))
        assertEquals(DotColor.samplePalette(palette, 0.75), DotColor.samplePalette(palette, -0.25))
    }

    @Test
    fun paletteBlendsBetweenNeighboursAndFromLastBackToFirst() {
        val palette = listOf(Rgb(1.0, 0.0, 0.0), Rgb(0.0, 1.0, 0.0), Rgb(0.0, 0.0, 1.0), Rgb(1.0, 1.0, 1.0))
        val between = DotColor.samplePalette(palette, 0.125)
        assertEquals(0.5, between.r, 1e-9)
        assertEquals(0.5, between.g, 1e-9)
        assertEquals(0.0, between.b, 1e-9)
        // Half-way between the last colour (white) and the first (red).
        val closing = DotColor.samplePalette(palette, 0.875)
        assertEquals(1.0, closing.r, 1e-9)
        assertEquals(0.5, closing.g, 1e-9)
        assertEquals(0.5, closing.b, 1e-9)
    }

    @Test
    fun aSingleColourPaletteIsThatColourEverywhere() {
        val only = Rgb.hex("#FFC857")
        assertEquals(only, DotColor.samplePalette(listOf(only), 0.37))
    }

    @Test
    fun warmColoursGetWarmWhiteAndCoolColoursCoolWhite() {
        assertEquals(500, DotColor.toMirek(Rgb(1.0, 0.0, 0.0), 153, 500))
        assertEquals(153, DotColor.toMirek(Rgb(0.0, 0.0, 1.0), 153, 500))
        assertEquals(327, DotColor.toMirek(Rgb.White, 153, 500))
    }

    @Test
    fun typedAddressesAreCleanedOrRejected() {
        assertEquals("192.168.1.20", normaliseHost("  192.168.1.20 "))
        assertEquals("192.168.1.20", normaliseHost("https://192.168.1.20/"))
        assertEquals("ecb5fa1a2b3c.local", normaliseHost("ECB5FA1A2B3C.local"))
        assertNull(normaliseHost(""))
        assertNull(normaliseHost("192.168.1.20:8080"))
        assertNull(normaliseHost("bridge name"))
        assertNull(normaliseHost("user@host"))
    }
}
