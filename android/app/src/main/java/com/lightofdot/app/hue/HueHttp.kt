package com.lightofdot.app.hue

import android.annotation.SuppressLint
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.IOException
import java.net.URL
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLException
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

data class HttpResponse(val status: Int, val body: String)

/** The one thing the API layer needs from the network, so tests can stand in for a bridge. */
interface HueTransport {
    val host: String

    suspend fun request(
        method: String,
        path: String,
        body: String? = null,
        headers: Map<String, String> = emptyMap(),
        readTimeoutMs: Int = DEFAULT_READ_TIMEOUT_MS,
    ): HttpResponse

    companion object {
        const val CONNECT_TIMEOUT_MS = 4_000
        const val DEFAULT_READ_TIMEOUT_MS = 5_000
        const val COMMAND_READ_TIMEOUT_MS = 3_000
    }
}

/**
 * Decides whether the certificate a bridge presents is acceptable.
 *
 * A Hue Bridge's certificate is issued by the manufacturer's private authority for the bridge's id, and the
 * app connects by IP address, so the usual checks cannot pass. Instead the certificate is pinned: while
 * pairing ([expectedFingerprint] is null) whatever the bridge presents is recorded in [seenFingerprint] and
 * stored once the user has pressed the bridge's button; from then on only that exact certificate is accepted.
 */
@SuppressLint("CustomX509TrustManager")
class BridgeTrust(private val expectedFingerprint: String?) : X509TrustManager {

    /** SHA-256 of the certificate most recently presented, as lowercase hex. */
    @Volatile
    var seenFingerprint: String? = null
        private set

    /** True when the last handshake was refused because the certificate was not the pinned one. */
    @Volatile
    var mismatch: Boolean = false
        private set

    override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
        throw CertificateException("Client certificates are not used.")
    }

    override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
        val leaf = chain?.firstOrNull() ?: throw CertificateException("The bridge sent no certificate.")
        val fingerprint = fingerprintOf(leaf.encoded)
        seenFingerprint = fingerprint
        if (expectedFingerprint != null && !fingerprint.equals(expectedFingerprint, ignoreCase = true)) {
            mismatch = true
            throw CertificateException("The certificate does not belong to the paired bridge.")
        }
        mismatch = false
    }

    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()

    companion object {
        fun fingerprintOf(der: ByteArray): String =
            MessageDigest.getInstance("SHA-256").digest(der).joinToString("") { byte ->
                (byte.toInt() and 0xFF).toString(16).padStart(2, '0')
            }
    }
}

/**
 * HTTPS to one bridge. The trust decision and host check belong to this connection only; nothing is changed
 * for the rest of the app.
 */
class HttpsTransport(override val host: String, val trust: BridgeTrust) : HueTransport {

    // Kept for the life of the transport so the platform can reuse connections between commands.
    private val socketFactory: SSLSocketFactory =
        SSLContext.getInstance("TLS").apply { init(null, arrayOf<TrustManager>(trust), null) }.socketFactory

    private val hostnameVerifier = HostnameVerifier { hostname, _ -> hostname.equals(host, ignoreCase = true) }

    override suspend fun request(
        method: String,
        path: String,
        body: String?,
        headers: Map<String, String>,
        readTimeoutMs: Int,
    ): HttpResponse = withContext(Dispatchers.IO) {
        try {
            val connection = URL("https://$host$path").openConnection() as HttpsURLConnection
            connection.sslSocketFactory = socketFactory
            connection.hostnameVerifier = hostnameVerifier
            connection.requestMethod = method
            connection.connectTimeout = HueTransport.CONNECT_TIMEOUT_MS
            connection.readTimeout = readTimeoutMs
            connection.useCaches = false
            connection.setRequestProperty("Accept", "application/json")
            for ((name, value) in headers) connection.setRequestProperty(name, value)
            if (body != null) {
                val bytes = body.toByteArray(Charsets.UTF_8)
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.setFixedLengthStreamingMode(bytes.size)
                connection.outputStream.use { it.write(bytes) }
            }
            val status = connection.responseCode
            // Reading the answer to its end hands the connection back for the next request.
            val stream = if (status >= 400) connection.errorStream else connection.inputStream
            val text = stream?.use { it.readBytes().toString(Charsets.UTF_8) } ?: ""
            HttpResponse(status, text)
        } catch (e: SSLException) {
            if (trust.mismatch) throw HueException.CertificateChanged()
            throw HueException.Unreachable(e)
        } catch (e: IOException) {
            throw HueException.Unreachable(e)
        }
    }
}
