package com.lightofdot.app.hue

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import com.lightofdot.app.l10n.L10n
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.net.Inet4Address
import java.net.URL
import java.util.Locale
import javax.net.ssl.HttpsURLConnection
import kotlin.coroutines.resume

/**
 * Finds Hue Bridges.
 *
 * Bridges announce themselves on the local network (mDNS, service `_hue._tcp`), which is what [search]
 * listens for. Only if nothing turns up within a few seconds does it ask the manufacturer's lookup service,
 * which knows the bridges behind this internet connection. Every candidate is asked who it is before it is
 * reported, so the list only ever shows real bridges.
 */
class HueDiscovery(context: Context) {

    private val appContext = context.applicationContext

    /** Asks the device at [rawHost] (an IP address or host name) whether it is a Hue Bridge. */
    suspend fun probe(rawHost: String): DiscoveredBridge {
        val host = normaliseHost(rawHost)
            ?: throw HueException.Api(0, L10n.connectAddressInvalid)
        val config = HueApi(HttpsTransport(host, BridgeTrust(expectedFingerprint = null))).fetchConfig()
        return DiscoveredBridge(id = config.bridgeId, host = host, name = config.name, modelId = config.modelId)
    }

    /** Emits each bridge once as it is found. Keeps listening until the collector stops. */
    fun search(): Flow<DiscoveredBridge> = channelFlow {
        val seen = HashSet<String>()
        val gate = Mutex()

        suspend fun offer(host: String, hintId: String?, hintModel: String?) {
            val bridge = (
                try {
                    probe(host)
                } catch (e: HueException) {
                    // It announced itself as a bridge but would not answer just now: still worth listing.
                    if (hintId != null) DiscoveredBridge(hintId, host, null, hintModel) else null
                }
                ) ?: return
            val fresh = gate.withLock { seen.add(bridge.id) }
            if (fresh) send(bridge)
        }

        val manager = appContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
        val lock = acquireMulticastLock()
        val found = Channel<NsdServiceInfo>(Channel.UNLIMITED)
        var listener: NsdManager.DiscoveryListener? = null

        if (manager != null) {
            val candidate = object : NsdManager.DiscoveryListener {
                override fun onDiscoveryStarted(serviceType: String) = Unit
                override fun onDiscoveryStopped(serviceType: String) = Unit
                override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) = Unit
                override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit
                override fun onServiceLost(serviceInfo: NsdServiceInfo) = Unit
                override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                    found.trySend(serviceInfo)
                }
            }
            try {
                manager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, candidate)
                listener = candidate
            } catch (e: RuntimeException) {
                // Local discovery is unavailable; the lookup service below is the fallback.
            }

            // The platform resolves one service at a time, so candidates are taken in turn.
            launch {
                for (info in found) {
                    val resolved = resolve(manager, info)
                        ?: run {
                            delay(RESOLVE_RETRY_MS)
                            resolve(manager, info)
                        }
                        ?: continue
                    val host = ipv4(resolved) ?: continue
                    offer(
                        host = host,
                        hintId = attribute(resolved, "bridgeid")?.lowercase(Locale.ROOT),
                        hintModel = attribute(resolved, "modelid"),
                    )
                }
            }
        }

        launch {
            delay(CLOUD_FALLBACK_MS)
            val nothingYet = gate.withLock { seen.isEmpty() }
            if (nothingYet) {
                for ((id, address) in cloudLookup()) offer(address, id, null)
            }
        }

        awaitClose {
            found.close()
            val active = listener
            if (manager != null && active != null) {
                try {
                    manager.stopServiceDiscovery(active)
                } catch (e: RuntimeException) {
                    // Already stopped.
                }
            }
            try {
                if (lock != null && lock.isHeld) lock.release()
            } catch (e: RuntimeException) {
                // Nothing to release.
            }
        }
    }

    private suspend fun resolve(manager: NsdManager, info: NsdServiceInfo): NsdServiceInfo? =
        suspendCancellableCoroutine { continuation ->
            val callback = object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                    if (continuation.isActive) continuation.resume(null)
                }

                override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                    if (continuation.isActive) continuation.resume(serviceInfo)
                }
            }
            try {
                @Suppress("DEPRECATION")
                manager.resolveService(info, callback)
            } catch (e: RuntimeException) {
                if (continuation.isActive) continuation.resume(null)
            }
        }

    @Suppress("DEPRECATION")
    private fun ipv4(info: NsdServiceInfo): String? = (info.host as? Inet4Address)?.hostAddress

    private fun attribute(info: NsdServiceInfo, name: String): String? =
        info.attributes[name]?.let { String(it, Charsets.UTF_8) }?.takeIf { it.isNotEmpty() }

    private fun acquireMulticastLock(): WifiManager.MulticastLock? = try {
        val wifi = appContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        wifi?.createMulticastLock("light-of-dot-discovery")?.apply {
            setReferenceCounted(false)
            acquire()
        }
    } catch (e: RuntimeException) {
        null
    }

    /** Asks the manufacturer's lookup service which bridges are behind this internet connection. */
    private suspend fun cloudLookup(): List<Pair<String, String>> = withContext(Dispatchers.IO) {
        try {
            val connection = URL(CLOUD_URL).openConnection() as HttpsURLConnection
            connection.connectTimeout = HueTransport.CONNECT_TIMEOUT_MS
            connection.readTimeout = HueTransport.DEFAULT_READ_TIMEOUT_MS
            connection.setRequestProperty("Accept", "application/json")
            if (connection.responseCode != 200) {
                connection.errorStream?.close()
                emptyList()
            } else {
                val text = connection.inputStream.use { it.readBytes().toString(Charsets.UTF_8) }
                HueJson.parseCloudDiscovery(text)
            }
        } catch (e: java.io.IOException) {
            emptyList()
        } catch (e: HueException) {
            emptyList()
        }
    }

    private companion object {
        const val SERVICE_TYPE = "_hue._tcp"
        const val CLOUD_URL = "https://discovery.meethue.com/"
        const val CLOUD_FALLBACK_MS = 3_000L
        const val RESOLVE_RETRY_MS = 300L
    }
}
