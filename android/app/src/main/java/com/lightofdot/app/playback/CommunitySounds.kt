package com.lightofdot.app.playback

import com.lightofdot.app.data.SoundFiles
import com.lightofdot.app.shows.CommunitySound
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

/**
 * The sound of a community show that was asked for and is not there yet: it is on its way ([fetching]), or
 * it could not be fetched, and the show's screen offers to try again or to leave it.
 */
data class AwaitedSound(val sound: CommunitySound, val fetching: Boolean)

/** Why a sound could not be fetched. */
class SoundFetchException(val reason: Reason) : IOException(reason.name) {
    enum class Reason {
        /** Not an address of the website over HTTPS, or the answer sent the app on to somewhere else. */
        NOT_ALLOWED,

        /** The website answered with something other than the file. */
        NOT_FOUND,

        /** More bytes arrived than the link promised. */
        TOO_LARGE,

        /** No network, or the website does not answer. */
        UNREACHABLE,
    }
}

/**
 * Fetches the sound of a community show from the website (spec/community-sound.md, section 4). This is the
 * only time the app asks the website for anything, and it happens only after the person chose to have the
 * sound. In the app it is [WebSoundFetcher]; tests put a stand-in here, so that none of them asks the real
 * website.
 */
fun interface SoundFetcher {
    /**
     * The bytes at [address]. Throws a [SoundFetchException] when the file cannot be had, when the answer
     * sends the app on to another host or away from HTTPS, and as soon as more than [limit] bytes have
     * arrived.
     */
    suspend fun fetch(address: String, limit: Int): ByteArray
}

/** What the fetch may ask, and what it may be sent on to. */
object SoundFetchRules {
    /** How often the website may send the app on to another address of its own. */
    const val MAX_REDIRECTS = 3

    /** Whether [address] is one the app asks at all: the website's folder of sounds, over HTTPS. */
    fun mayAsk(address: String): Boolean =
        address.startsWith(CommunitySound.SOUNDS_AT) && '/' !in address.substring(CommunitySound.SOUNDS_AT.length) &&
            address.length > CommunitySound.SOUNDS_AT.length

    /**
     * Whether an answer that says "ask at [to] instead" may be followed from [from]: only over HTTPS, and
     * only to the same host. Anything else ends the fetch.
     */
    fun mayFollow(from: URL, to: URL): Boolean =
        to.protocol == "https" && from.protocol == "https" && to.host.equals(from.host, ignoreCase = true) &&
            to.userInfo == null && (to.port == -1 || to.port == 443)
}

/**
 * The fetch as the app does it: one plain GET over HTTPS. It sends no cookies and nothing about the person
 * or the device (the name it gives itself is the app's, with no version and no device), keeps nothing in a
 * cache and takes nothing from one, and decides about every redirect itself.
 */
class WebSoundFetcher(private val connectMs: Int = 15_000, private val readMs: Int = 20_000) : SoundFetcher {

    override suspend fun fetch(address: String, limit: Int): ByteArray = withContext(Dispatchers.IO) { get(address, limit) }

    private fun get(address: String, limit: Int): ByteArray {
        if (!SoundFetchRules.mayAsk(address)) throw SoundFetchException(SoundFetchException.Reason.NOT_ALLOWED)
        var url = URL(address)
        for (hop in 0..SoundFetchRules.MAX_REDIRECTS) {
            val connection = try {
                url.openConnection() as? HttpsURLConnection
            } catch (e: IOException) {
                throw SoundFetchException(SoundFetchException.Reason.UNREACHABLE)
            } ?: throw SoundFetchException(SoundFetchException.Reason.NOT_ALLOWED)
            try {
                connection.requestMethod = "GET"
                connection.instanceFollowRedirects = false
                connection.useCaches = false
                connection.connectTimeout = connectMs
                connection.readTimeout = readMs
                connection.setRequestProperty("User-Agent", "LightOfHuedot")
                connection.setRequestProperty("Accept", "*/*")
                // As the bytes are: the size and the sum are those of the file itself.
                connection.setRequestProperty("Accept-Encoding", "identity")
                connection.setRequestProperty("Cache-Control", "no-cache")
                val status = connection.responseCode
                if (status in REDIRECTS) {
                    val next = connection.getHeaderField("Location")?.let { runCatching { URL(url, it) }.getOrNull() }
                    if (next == null || !SoundFetchRules.mayFollow(url, next)) {
                        throw SoundFetchException(SoundFetchException.Reason.NOT_ALLOWED)
                    }
                    url = next
                    continue
                }
                if (status != HttpURLConnection.HTTP_OK) throw SoundFetchException(SoundFetchException.Reason.NOT_FOUND)
                if (connection.contentLengthLong > limit) throw SoundFetchException(SoundFetchException.Reason.TOO_LARGE)
                return connection.inputStream.use { input ->
                    val bytes = ByteArrayOutputStream(limit.coerceAtMost(1 shl 20))
                    val buffer = ByteArray(32 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        // It stops as soon as more has arrived than the link promised.
                        if (bytes.size() + read > limit) throw SoundFetchException(SoundFetchException.Reason.TOO_LARGE)
                        bytes.write(buffer, 0, read)
                    }
                    bytes.toByteArray()
                }
            } catch (e: SoundFetchException) {
                throw e
            } catch (e: IOException) {
                throw SoundFetchException(SoundFetchException.Reason.UNREACHABLE)
            } catch (e: SecurityException) {
                throw SoundFetchException(SoundFetchException.Reason.UNREACHABLE)
            } finally {
                connection.disconnect()
            }
        }
        // Sent on once too often.
        throw SoundFetchException(SoundFetchException.Reason.NOT_ALLOWED)
    }

    private companion object {
        val REDIRECTS = setOf(301, 302, 303, 307, 308)
    }
}

/**
 * Brings the sound of a community show to the device: fetches it, checks it and keeps it as the show's sound
 * (spec/community-sound.md, section 4). The file is kept only if it is exactly as long as the link said, its
 * SHA-256 is the link's, and the device can play it. Whatever goes wrong, nothing is left behind and the
 * sound the show has, if any, is untouched.
 */
class CommunitySounds(
    private val fetcher: SoundFetcher,
    private val files: SoundFiles,
    /** Whether the device can play a file; in the app, [ShowSound.canPlay]. */
    private val canPlay: suspend (File) -> Boolean,
) {
    /** Returns whether the sound is now the sound of the show [showId]. */
    suspend fun fetch(showId: String, sound: CommunitySound): Boolean {
        val bytes = try {
            fetcher.fetch(sound.address, sound.size)
        } catch (e: CancellationException) {
            throw e
        } catch (e: IOException) {
            return false
        }
        val incoming = try {
            withContext(Dispatchers.IO) {
                // What is not the file the link named is not written anywhere.
                if (isTheFile(bytes, sound)) files.copyIn(showId, bytes.inputStream(), limit = sound.size.toLong()) else null
            }
        } catch (e: IOException) {
            null
        } ?: return false
        val playable = try {
            canPlay(incoming)
        } catch (e: CancellationException) {
            // No longer wanted: the person left it, or picked a file of their own meanwhile.
            incoming.delete()
            throw e
        }
        if (!playable || !files.keep(showId, incoming)) {
            incoming.delete()
            return false
        }
        return true
    }

    companion object {
        /** Whether what arrived is the file the link named: as long as it said, and with its SHA-256. */
        fun isTheFile(bytes: ByteArray, sound: CommunitySound): Boolean =
            bytes.size == sound.size && sha256(bytes) == sound.sum

        fun sha256(bytes: ByteArray): String =
            MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it.toInt() and 0xFF) }
    }
}
