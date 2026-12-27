package com.lightofdot.app.sound

/**
 * Takes the windows of samples a microphone delivers and keeps the latest [SoundReading] made from them.
 *
 * Windows arrive more often than a show can use them, so one is analysed only when [MIN_INTERVAL_MS] have
 * passed since the last one that was; the rest are dropped unheard. A reading older than [FRESH_FOR_MS] counts
 * as silence, so a microphone that has stopped delivering never leaves the lights on a stale sound.
 *
 * [offer] is called from the thread that reads the microphone and [reading] from the thread that runs the
 * show. Times are milliseconds on any clock that only moves forward.
 */
class SoundMeter(sampleRate: Double) {

    private class Stamped(val reading: SoundReading, val atMs: Long)

    private val analyzer = SoundAnalyzer(sampleRate)
    private val window = FloatArray(SoundAnalyzer.WINDOW_SIZE)

    /** When the last analysed window arrived; only the microphone's thread touches it. */
    private var analysedAtMs: Long? = null

    @Volatile
    private var latest: Stamped? = null

    /**
     * Hands over one window of 16-bit samples that was complete at [nowMs]. Returns whether it was analysed.
     */
    fun offer(samples: ShortArray, nowMs: Long): Boolean {
        val before = analysedAtMs
        if (before != null && nowMs - before < MIN_INTERVAL_MS) return false
        val size = minOf(samples.size, window.size)
        for (index in 0 until size) window[index] = samples[index] / FULL_SCALE
        val heard = if (size == window.size) window else window.copyOf(size)
        val secondsSinceLast = if (before == null) 0.0 else (nowMs - before) / 1_000.0
        analysedAtMs = nowMs
        latest = Stamped(analyzer.analyze(heard, secondsSinceLast), nowMs)
        return true
    }

    /** What is being heard at [nowMs]: the latest reading, or silence when there is no fresh one. */
    fun reading(nowMs: Long): SoundReading {
        val current = latest ?: return SoundReading.SILENT
        return if (nowMs - current.atMs > FRESH_FOR_MS) SoundReading.SILENT else current.reading
    }

    companion object {
        const val MIN_INTERVAL_MS = 60L
        const val FRESH_FOR_MS = 500L

        /** One more than the largest 16-bit sample, so samples land in -1..1. */
        private const val FULL_SCALE = 32_768f
    }
}
