package com.lightofdot.app

import com.lightofdot.app.sound.SoundAnalyzer
import com.lightofdot.app.sound.SoundMeter
import com.lightofdot.app.sound.SoundReading
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.sin

/** The meter is what stands between the microphone and the show; its clock here is made up. */
class SoundMeterTest {

    private fun tone(frequency: Double, amplitude: Double, sampleRate: Double = 48_000.0) =
        ShortArray(SoundAnalyzer.WINDOW_SIZE) { index ->
            (amplitude * 32_767 * sin(2 * PI * frequency * index / sampleRate)).toInt().toShort()
        }

    @Test
    fun itHearsNothingBeforeTheFirstWindow() {
        assertEquals(SoundReading.SILENT, SoundMeter(48_000.0).reading(nowMs = 0))
    }

    @Test
    fun aWindowOfSixteenBitSamplesBecomesAReading() {
        val meter = SoundMeter(48_000.0)

        assertTrue(meter.offer(tone(220.0, 0.5), nowMs = 1_000))

        val heard = meter.reading(nowMs = 1_010)
        assertEquals(220.0, heard.pitchHz!!, 1.5)
        assertEquals(1.0, heard.level, 1e-9)
        assertTrue(heard.clarity > 0.9)
    }

    @Test
    fun windowsThatComeSoonerThanSixtyMillisecondsAreDropped() {
        val meter = SoundMeter(48_000.0)
        assertTrue(meter.offer(tone(220.0, 0.5), nowMs = 1_000))

        assertFalse(meter.offer(tone(440.0, 0.5), nowMs = 1_043))
        assertEquals(220.0, meter.reading(nowMs = 1_043).pitchHz!!, 1.5)

        assertFalse(meter.offer(tone(440.0, 0.5), nowMs = 1_059))
        assertTrue(meter.offer(tone(440.0, 0.5), nowMs = 1_060))
        assertEquals(440.0, meter.reading(nowMs = 1_060).pitchHz!!, 3.0)
    }

    @Test
    fun theTimeBetweenAnalysedWindowsLetsTheLoudnessCeilingFall() {
        val meter = SoundMeter(48_000.0)
        meter.offer(tone(220.0, 0.5), nowMs = 0)
        // 0.1 s later the ceiling has fallen by 0.3 dB, as in the analyser's own test of the same sounds.
        meter.offer(tone(220.0, 0.05), nowMs = 100)

        assertEquals(0.516, meter.reading(nowMs = 100).level, 0.02)
    }

    @Test
    fun aReadingOlderThanHalfASecondCountsAsSilence() {
        val meter = SoundMeter(48_000.0)
        meter.offer(tone(220.0, 0.5), nowMs = 2_000)

        assertTrue(meter.reading(nowMs = 2_500).level > 0)
        assertEquals(SoundReading.SILENT, meter.reading(nowMs = 2_501))
    }

    @Test
    fun aQuietRoomIsSilence() {
        val meter = SoundMeter(44_100.0)
        meter.offer(ShortArray(SoundAnalyzer.WINDOW_SIZE), nowMs = 10)

        assertEquals(SoundReading.SILENT, meter.reading(nowMs = 10))
    }
}
