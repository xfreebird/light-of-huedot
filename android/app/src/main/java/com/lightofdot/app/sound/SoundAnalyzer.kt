package com.lightofdot.app.sound

import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Turns a short window of microphone samples into a [SoundReading]. It keeps nothing of the sound itself: only
 * how loud the room has been lately, so that loudness is measured against the room and not against a fixed
 * scale. The sums are the same in the iOS app; change both when you change one.
 *
 * The note is found with the McLeod pitch method: the window is compared with itself shifted by every lag in
 * turn, and the first lag at which it matches itself almost as well as it ever does is one period of the note.
 * Taking the first such lag, and not the best one, is what keeps a note from being heard an octave too low.
 */
class SoundAnalyzer(private val sampleRate: Double) {

    /** The loudest the room has been lately, in decibels. It falls slowly so a quieter room is followed. */
    private var peakDb = QUIETEST_PEAK_DB

    /**
     * Reads one window of mono samples in -1..1; [WINDOW_SIZE] of them is what the limits here are made for.
     * [secondsSinceLast] is the time since the window before this one, which is how far the ceiling may have
     * fallen in between.
     */
    fun analyze(samples: FloatArray, secondsSinceLast: Double): SoundReading {
        if (samples.isEmpty()) return SoundReading.SILENT
        val centered = withoutMean(samples)
        val db = decibels(centered)
        val waited = if (secondsSinceLast > 0.0) secondsSinceLast else 0.0
        peakDb = maxOf(QUIETEST_PEAK_DB, db, peakDb - PEAK_FALL_DB_PER_SECOND * waited)
        if (db < SILENCE_DB) return SoundReading.SILENT

        val level = ((db - SILENCE_DB) / (peakDb - SILENCE_DB)).coerceIn(0.0, 1.0)
        val pitch = pitchOf(centered)
        return SoundReading(level = level, pitchHz = pitch.hz, clarity = pitch.clarity)
    }

    /** A microphone rests a little off zero; that offset is not sound, so it is taken out first. */
    private fun withoutMean(samples: FloatArray): DoubleArray {
        var sum = 0.0
        for (sample in samples) sum += sample
        val mean = sum / samples.size
        return DoubleArray(samples.size) { samples[it] - mean }
    }

    private fun decibels(samples: DoubleArray): Double {
        var energy = 0.0
        for (sample in samples) energy += sample * sample
        val rms = sqrt(energy / samples.size)
        return 20.0 * log10(max(rms, QUIETEST_RMS))
    }

    private class Pitch(val hz: Double?, val clarity: Double)

    private fun pitchOf(samples: DoubleArray): Pitch {
        // Voices and instruments are found well below 1 kHz, so a few samples are averaged into one. That makes
        // the comparison below several times cheaper.
        val factor = max(1, floor(sampleRate / DECIMATED_RATE_HZ).toInt())
        val count = samples.size / factor
        val rate = sampleRate / factor
        val signal = DoubleArray(count) { index ->
            var sum = 0.0
            for (offset in 0 until factor) sum += samples[index * factor + offset]
            sum / factor
        }

        val shortestLag = floor(rate / HIGHEST_PITCH_HZ).toInt()
        val longestLag = min(ceil(rate / LOWEST_PITCH_HZ).toInt(), count / 2)
        val match = selfSimilarity(signal, longestLag)

        // Right next to lag 0 the signal always matches itself; the search starts once that has worn off.
        var lag = 1
        while (lag <= longestLag && match[lag] >= 0.0) lag += 1
        if (lag > longestLag) return Pitch(hz = null, clarity = 0.0)

        // The best lag of each stretch of lags at which the signal matches itself.
        val peaks = ArrayList<Int>()
        while (lag <= longestLag) {
            if (match[lag] <= 0.0) {
                lag += 1
                continue
            }
            var best = lag
            while (lag <= longestLag && match[lag] > 0.0) {
                if (match[lag] > match[best]) best = lag
                lag += 1
            }
            // A stretch that runs into the longest lag and is still rising there has not shown its peak.
            val unfinished = lag > longestLag && best == longestLag
            if (best >= shortestLag && !unfinished) peaks += best
        }

        val highest = peaks.maxOfOrNull { match[it] } ?: return Pitch(hz = null, clarity = 0.0)
        if (highest < CLEAR_ENOUGH) return Pitch(hz = null, clarity = highest.coerceIn(0.0, 1.0))

        val period = peaks.first { match[it] >= FIRST_PEAK_SHARE * highest }
        return Pitch(
            hz = rate / (period + peakShift(match, period, longestLag)),
            clarity = match[period].coerceIn(0.0, 1.0),
        )
    }

    /**
     * How well the signal matches itself shifted by each lag from 0 to [longestLag]: 1 for a perfect match, -1
     * for a perfect opposite. It is the normalised square difference function of the McLeod method.
     */
    private fun selfSimilarity(signal: DoubleArray, longestLag: Int): DoubleArray {
        val count = signal.size
        // squares[i] is the sum of the first i squared samples, so any run of them is one subtraction.
        val squares = DoubleArray(count + 1)
        for (index in 0 until count) squares[index + 1] = squares[index] + signal[index] * signal[index]

        return DoubleArray(longestLag + 1) { lag ->
            var product = 0.0
            for (index in 0 until count - lag) product += signal[index] * signal[index + lag]
            val energy = squares[count - lag] + (squares[count] - squares[lag])
            if (energy > 0.0) 2.0 * product / energy else 0.0
        }
    }

    /**
     * The true peak lies between whole lags; a parabola through the peak and its two neighbours says how far
     * from [lag] it is.
     */
    private fun peakShift(match: DoubleArray, lag: Int, longestLag: Int): Double {
        if (lag + 1 > longestLag) return 0.0
        val before = match[lag - 1]
        val at = match[lag]
        val after = match[lag + 1]
        val bend = before - 2.0 * at + after
        return if (bend != 0.0) 0.5 * (before - after) / bend else 0.0
    }

    companion object {
        /** The number of samples in one window. */
        const val WINDOW_SIZE = 2_048

        /** Quieter than this is treated as silence. */
        private const val SILENCE_DB = -50.0

        /** The ceiling never falls below this, so the hiss of a quiet room is not turned up to full. */
        private const val QUIETEST_PEAK_DB = -30.0
        private const val PEAK_FALL_DB_PER_SECOND = 3.0
        private const val QUIETEST_RMS = 1e-7

        private const val DECIMATED_RATE_HZ = 12_000.0
        private const val HIGHEST_PITCH_HZ = 1_000.0
        private const val LOWEST_PITCH_HZ = 70.0

        /** A peak lower than this is not a note. */
        private const val CLEAR_ENOUGH = 0.6

        /** The first peak at least this share of the highest one is taken as the note. */
        private const val FIRST_PEAK_SHARE = 0.9
    }
}
