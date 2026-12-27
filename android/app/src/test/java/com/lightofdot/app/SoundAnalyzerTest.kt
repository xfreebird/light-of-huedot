package com.lightofdot.app

import com.lightofdot.app.sound.SoundAnalyzer
import com.lightofdot.app.sound.SoundReading
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.random.Random

/** The same sounds, with the same expected readings, are tested in the iOS app. */
class SoundAnalyzerTest {

    /** One window of a sum of sine waves, each given as frequency to amplitude. */
    private fun tone(sampleRate: Double, vararg parts: Pair<Double, Double>): FloatArray =
        FloatArray(SoundAnalyzer.WINDOW_SIZE) { i ->
            parts.sumOf { (frequency, amplitude) -> amplitude * sin(2 * PI * frequency * i / sampleRate) }.toFloat()
        }

    @Test
    fun aClearToneGivesItsPitchFullLevelAndHighClarity() {
        val reading = SoundAnalyzer(48_000.0).analyze(tone(48_000.0, 220.0 to 0.5), 0.0)
        assertEquals(220.0, reading.pitchHz!!, 1.5)
        assertTrue("clarity was ${reading.clarity}", reading.clarity > 0.9)
        assertEquals(1.0, reading.level, 1e-9)
    }

    @Test
    fun aHigherToneIsFoundAtTheOtherCommonSampleRate() {
        val reading = SoundAnalyzer(44_100.0).analyze(tone(44_100.0, 440.0 to 0.5), 0.0)
        assertEquals(440.0, reading.pitchHz!!, 3.0)
    }

    @Test
    fun aLowToneIsFound() {
        val reading = SoundAnalyzer(48_000.0).analyze(tone(48_000.0, 110.0 to 0.5), 0.0)
        assertEquals(110.0, reading.pitchHz!!, 1.0)
    }

    @Test
    fun aToneWithAnOvertoneIsHeardAsItsLowerNote() {
        val reading = SoundAnalyzer(48_000.0).analyze(tone(48_000.0, 220.0 to 0.5, 440.0 to 0.25), 0.0)
        assertEquals(220.0, reading.pitchHz!!, 2.0)
    }

    @Test
    fun noSoundAtAllIsSilent() {
        assertEquals(SoundReading.SILENT, SoundAnalyzer(48_000.0).analyze(FloatArray(SoundAnalyzer.WINDOW_SIZE), 0.0))
    }

    @Test
    fun aVeryFaintToneIsSilent() {
        assertEquals(SoundReading.SILENT, SoundAnalyzer(48_000.0).analyze(tone(48_000.0, 220.0 to 0.001), 0.0))
    }

    @Test
    fun noiseHasALevelButNoPitch() {
        val random = Random(20261227)
        val noise = FloatArray(SoundAnalyzer.WINDOW_SIZE) { (random.nextDouble() * 2 - 1).toFloat() * 0.2f }
        val reading = SoundAnalyzer(48_000.0).analyze(noise, 0.0)
        assertNull(reading.pitchHz)
        assertTrue(reading.level > 0.0)
        assertTrue(reading.clarity in 0.0..1.0)
    }

    @Test
    fun aQuieterSoundAfterALoudOneIsMeasuredAgainstTheLoudOne() {
        val analyzer = SoundAnalyzer(48_000.0)
        analyzer.analyze(tone(48_000.0, 220.0 to 0.5), 0.0)
        val quieter = analyzer.analyze(tone(48_000.0, 220.0 to 0.05), 0.1)
        assertEquals(0.516, quieter.level, 0.02)
        assertNotNull(quieter.pitchHz)
    }

    @Test
    fun theCeilingComesBackDownWhileTheRoomStaysQuiet() {
        val analyzer = SoundAnalyzer(48_000.0)
        analyzer.analyze(tone(48_000.0, 220.0 to 0.5), 0.0)
        // Seven seconds later the ceiling has fallen 21 dB, to its lowest of -30 dB, which this tone is above.
        val later = analyzer.analyze(tone(48_000.0, 220.0 to 0.05), 7.0)
        assertEquals(1.0, later.level, 1e-9)
    }

    @Test
    fun aSteadyOffsetInTheSignalDoesNotCountAsSound() {
        val offset = FloatArray(SoundAnalyzer.WINDOW_SIZE) { 0.4f }
        assertEquals(SoundReading.SILENT, SoundAnalyzer(48_000.0).analyze(offset, 0.0))
    }

    /** Hues are places on a wheel, so 0.999 is next to 0.0. */
    private fun assertHue(expected: Double, actual: Double, tolerance: Double) {
        assertTrue("hue $actual is outside 0..1", actual >= 0.0 && actual < 1.0)
        val apart = abs(expected - actual)
        assertTrue("expected hue $expected but was $actual", minOf(apart, 1.0 - apart) <= tolerance)
    }

    @Test
    fun eachOctaveGoesOnceRoundTheColourWheel() {
        assertHue(0.0, SoundReading.hueOf(110.0), 1e-9)
        assertHue(0.0, SoundReading.hueOf(220.0), 1e-9)
        assertHue(0.0, SoundReading.hueOf(440.0), 1e-9)
        assertHue(0.25, SoundReading.hueOf(261.63), 0.001)
        assertHue(0.583, SoundReading.hueOf(329.63), 0.001)
        // Below the reference note the wheel carries on the other way round.
        assertHue(0.5, SoundReading.hueOf(77.78), 0.001)
    }

    @Test
    fun thePreviewSoundRisesAndFallsWithoutAMicrophone() {
        val start = SoundReading.demo(0.0)
        assertEquals(220.0 * Math.pow(2.0, 0.5), start.pitchHz!!, 1e-9)
        assertEquals(0.6, start.level, 1e-9)
        assertEquals(0.9, start.clarity, 0.0)

        // A quarter of the way through its eight seconds the note is at its highest.
        assertEquals(440.0, SoundReading.demo(2_000.0).pitchHz!!, 1e-9)
        // A quarter of the way through its 1.7 seconds the level is at its highest.
        assertEquals(1.0, SoundReading.demo(425.0).level, 1e-9)
        for (ms in 0..20_000 step 125) {
            val reading = SoundReading.demo(ms.toDouble())
            assertTrue(reading.level in 0.2 - 1e-9..1.0 + 1e-9)
            assertTrue(reading.pitchHz!! in 220.0 - 1e-9..440.0 + 1e-9)
        }
    }
}
