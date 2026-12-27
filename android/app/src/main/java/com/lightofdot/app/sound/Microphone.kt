package com.lightofdot.app.sound

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.SystemClock
import androidx.core.content.ContextCompat
import kotlin.concurrent.thread

/**
 * Listens to the room for the Live Sound show. The samples are turned into a [SoundReading] on this device and
 * then overwritten by the next ones: nothing is stored and nothing is sent anywhere.
 *
 * The microphone is open only between [start] and [stop]. The app calls [start] when that show plays while the
 * app is on screen and [stop] as soon as either is no longer true.
 */
class Microphone(context: Context) {

    private val appContext = context.applicationContext

    /** The open microphone with the thread that reads it. */
    private class Session(val record: AudioRecord, val meter: SoundMeter) {
        @Volatile
        var open = true
        var reader: Thread? = null
    }

    private var session: Session? = null

    val isListening: Boolean get() = session != null

    val isAllowed: Boolean
        get() = ContextCompat.checkSelfPermission(appContext, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    /**
     * Opens the microphone, if it is not open already. Returns false when the user has not allowed it or the
     * device would not hand it over, for example during a phone call.
     */
    fun start(): Boolean {
        if (session != null) return true
        if (!isAllowed) return false
        val opened = open() ?: return false
        try {
            opened.record.startRecording()
        } catch (e: IllegalStateException) {
            opened.record.release()
            return false
        }
        if (opened.record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            opened.record.release()
            return false
        }
        opened.reader = thread(name = "microphone", isDaemon = true) { read(opened) }
        session = opened
        return true
    }

    /** Closes the microphone. The reading goes silent at once. */
    fun stop() {
        val closing = session ?: return
        session = null
        closing.open = false
        try {
            // Ends a read that is waiting for samples, so the thread sees it has been told to stop.
            closing.record.stop()
        } catch (e: IllegalStateException) {
            // Already stopped by the system.
        }
        // The thread lets go of the microphone when it leaves its loop; see read().
    }

    /** What the microphone hears now; silence while it is closed. */
    fun reading(): SoundReading = session?.meter?.reading(SystemClock.elapsedRealtime()) ?: SoundReading.SILENT

    private fun read(session: Session) {
        val samples = ShortArray(SoundAnalyzer.WINDOW_SIZE)
        try {
            while (session.open) {
                var filled = 0
                while (session.open && filled < samples.size) {
                    val count = session.record.read(samples, filled, samples.size - filled)
                    // Zero or less means the microphone was stopped or taken away.
                    if (count <= 0) return
                    filled += count
                }
                if (session.open) session.meter.offer(samples, SystemClock.elapsedRealtime())
            }
        } finally {
            session.record.release()
        }
    }

    /**
     * Finds a way to record that the device supports. It prefers a source that leaves the loudness alone:
     * automatic gain would turn quiet sounds up and loud ones down, and the lights would no longer follow.
     */
    @SuppressLint("MissingPermission") // start() has checked it.
    private fun open(): Session? {
        for (source in sources()) {
            for (rate in SAMPLE_RATES) {
                val smallest = AudioRecord.getMinBufferSize(rate, CHANNEL, ENCODING)
                if (smallest <= 0) continue
                val bytes = maxOf(smallest, SoundAnalyzer.WINDOW_SIZE * BYTES_PER_SAMPLE * 2)
                val record = try {
                    AudioRecord(source, rate, CHANNEL, ENCODING, bytes)
                } catch (e: IllegalArgumentException) {
                    continue
                } catch (e: SecurityException) {
                    return null
                }
                if (record.state == AudioRecord.STATE_INITIALIZED) {
                    return Session(record, SoundMeter(rate.toDouble()))
                }
                record.release()
            }
        }
        return null
    }

    private fun sources(): List<Int> {
        val audio = appContext.getSystemService(AudioManager::class.java)
        val unprocessed = audio?.getProperty(AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED) == "true"
        return listOfNotNull(
            MediaRecorder.AudioSource.UNPROCESSED.takeIf { unprocessed },
            // Tuned for speech recognition, which also wants the sound as it is: no automatic gain.
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
        )
    }

    private companion object {
        val SAMPLE_RATES = listOf(48_000, 44_100)
        const val CHANNEL = AudioFormat.CHANNEL_IN_MONO
        const val ENCODING = AudioFormat.ENCODING_PCM_16BIT
        const val BYTES_PER_SAMPLE = 2
    }
}
