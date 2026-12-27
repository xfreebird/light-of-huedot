package com.lightofdot.app.sound

import kotlin.math.PI
import kotlin.math.floor
import kotlin.math.log2
import kotlin.math.pow
import kotlin.math.sin

/**
 * What was heard in one short moment: how loud it was compared with the loudest the room has been lately
 * ([level], 0..1), the note if there was a clear one ([pitchHz], null for noise or silence), and how sure the
 * note is ([clarity], 0..1).
 */
data class SoundReading(val level: Double, val pitchHz: Double?, val clarity: Double) {
    companion object {
        val SILENT = SoundReading(level = 0.0, pitchHz = null, clarity = 0.0)

        /** The note every octave of which is red. */
        const val RED_NOTE_HZ = 110.0

        /**
         * The place of a note on the colour wheel, 0..1: each octave goes once round it, so a note keeps its
         * colour whichever octave it is sung in. 110, 220 and 440 Hz are red.
         */
        fun hueOf(pitchHz: Double): Double {
            val octaves = log2(pitchHz / RED_NOTE_HZ)
            return if (octaves.isFinite()) octaves - floor(octaves) else 0.0
        }

        /**
         * A made-up sound for previews, which never open the microphone: a clear note that glides up an octave
         * and back every eight seconds while the loudness swells every 1.7 seconds.
         */
        fun demo(elapsedMs: Double): SoundReading {
            val seconds = elapsedMs / 1_000.0
            return SoundReading(
                level = 0.6 + 0.4 * sin(2 * PI * seconds / 1.7),
                pitchHz = 220.0 * 2.0.pow(0.5 + 0.5 * sin(2 * PI * seconds / 8.0)),
                clarity = 0.9,
            )
        }
    }
}
