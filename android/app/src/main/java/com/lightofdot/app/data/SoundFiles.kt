package com.lightofdot.app.data

import android.content.Context
import java.io.File
import java.io.IOException
import java.io.InputStream

/**
 * The app's own copies of the sounds that shows have (spec/show-sound.md), one file for a show, under the
 * show's id. A sound is picked once and copied here, so the file it came from can be moved or deleted.
 *
 * The folder is in the part of the app's storage that the system never backs up and never moves to another
 * phone ([Context.getNoBackupFilesDir]): a sound stays on the device.
 */
class SoundFiles(private val folder: File) {

    constructor(context: Context) : this(File(context.applicationContext.noBackupFilesDir, FOLDER))

    /** Where the sound of the show [showId] is, whether or not there is one. */
    fun fileFor(showId: String): File = File(folder, fileName(showId))

    fun has(showId: String): Boolean = fileFor(showId).isFile

    /**
     * Copies what [input] holds to a file beside the sounds, without touching the sound the show has. Returns
     * that file, or null when there is more than [limit] bytes of it; then nothing is left behind.
     */
    @Throws(IOException::class)
    fun copyIn(showId: String, input: InputStream, limit: Long = MAX_BYTES): File? {
        folder.mkdirs()
        val incoming = File(folder, fileName(showId) + INCOMING)
        var copied = 0L
        var fits = true
        try {
            incoming.outputStream().use { out ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    copied += read
                    if (copied > limit) {
                        fits = false
                        break
                    }
                    out.write(buffer, 0, read)
                }
            }
        } catch (e: IOException) {
            incoming.delete()
            throw e
        }
        if (!fits) {
            incoming.delete()
            return null
        }
        return incoming
    }

    /** Makes [incoming], a file from [copyIn], the sound of the show, in place of the one it had. */
    fun keep(showId: String, incoming: File): Boolean {
        val target = fileFor(showId)
        if (incoming.renameTo(target)) return true
        // Some file systems do not rename over a file that is there.
        target.delete()
        return incoming.renameTo(target)
    }

    /** Removes the show's sound, and a copy that was on its way in. */
    fun delete(showId: String) {
        fileFor(showId).delete()
        File(folder, fileName(showId) + INCOMING).delete()
    }

    /** Copies that were on their way in when the app was closed. */
    fun clearLeftovers() {
        folder.listFiles()?.filter { it.name.endsWith(INCOMING) }?.forEach { it.delete() }
    }

    companion object {
        const val FOLDER = "sounds"

        /** The largest file that can be a sound: 100 MB. */
        const val MAX_BYTES = 100L * 1024 * 1024

        private const val INCOMING = ".incoming"

        /**
         * The name of a show's file: its id, with everything but letters, digits, "-" and "_" written as the
         * bytes it is made of. An id can come from a backup, so it is never trusted to be a safe file name.
         */
        fun fileName(showId: String): String {
            val name = StringBuilder()
            for (byte in showId.toByteArray(Charsets.UTF_8)) {
                val char = byte.toInt().toChar()
                val plain = char in 'a'..'z' || char in 'A'..'Z' || char in '0'..'9' || char == '-' || char == '_'
                if (plain) name.append(char) else name.append('%').append("%02x".format(byte.toInt() and 0xFF))
            }
            return name.toString().take(MAX_NAME).ifEmpty { "%" }
        }

        private const val MAX_NAME = 120
    }
}
