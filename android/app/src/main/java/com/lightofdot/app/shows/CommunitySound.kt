package com.lightofdot.app.shows

/**
 * The sound a show from the community gallery comes with, as its link names it: the file's name on the
 * website, its size and its SHA-256 (spec/community-sound.md, section 3). [ShareLink.soundIn] reads it.
 *
 * Whatever arrives in a link is treated as something a stranger wrote. Only a name of the one plain form is
 * taken, so nothing but a file of the website's own folder of sounds can ever be asked for; the size says
 * when to stop reading, and the sum says whether what arrived is the file that was meant.
 */
data class CommunitySound(
    /** The file's name: small letters and digits in groups joined by single hyphens, then `.mp3` or `.m4a`. */
    val file: String,
    /** The file's size in bytes, from 1 to [MAX_BYTES]. */
    val size: Int,
    /** The file's SHA-256, as 64 hexadecimal digits in lower case. */
    val sum: String,
) {
    /** The one address the file is fetched from. */
    val address: String get() = SOUNDS_AT + file

    companion object {
        /** Where the website serves the sounds. It is fixed here: nothing but the file's name comes from a link. */
        const val SOUNDS_AT = "https://xfreebird.github.io/light-of-huedot/community/sounds/"
        const val MAX_NAME_CHARS = 64

        /** 5 MiB. */
        const val MAX_BYTES = 5 * 1024 * 1024

        private val NAME = Regex("[a-z0-9]+(-[a-z0-9]+)*\\.(mp3|m4a)")
        private val SIZE = Regex("[1-9][0-9]{0,6}")
        private val SUM = Regex("[0-9a-f]{64}")

        /** A sound from the three values as a link writes them; null when one is missing or not as the contract says. */
        fun of(file: String?, size: String?, sum: String?): CommunitySound? {
            if (file == null || size == null || sum == null) return null
            if (file.length > MAX_NAME_CHARS || !NAME.matches(file)) return null
            if (!SIZE.matches(size)) return null
            val bytes = size.toInt()
            if (bytes > MAX_BYTES) return null
            if (!SUM.matches(sum)) return null
            return CommunitySound(file, bytes, sum)
        }
    }
}
