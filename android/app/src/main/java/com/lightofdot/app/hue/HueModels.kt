package com.lightofdot.app.hue

import com.lightofdot.app.l10n.L10n
import java.util.Locale

/** One lamp as the bridge describes it. Only lamps that can dim take part in shows. */
data class HueLight(
    val id: String,
    val name: String,
    /** The device that owns this light service; rooms list devices, not lights. */
    val deviceId: String,
    val supportsDimming: Boolean,
    val supportsColor: Boolean,
    val supportsColorTemperature: Boolean,
    val mirekMin: Int = 153,
    val mirekMax: Int = 500,
    val isOn: Boolean = false,
    /** 0..100, as the bridge reports it. */
    val brightness: Double = 0.0,
    val x: Double? = null,
    val y: Double? = null,
    /** Set only while the lamp is in colour-temperature mode. */
    val mirek: Int? = null,
)

enum class GroupKind { HOME, ROOM, ZONE }

/** A set of lights a show can run on. [groupedLightId] lets one command reach all of them at once. */
data class HueGroup(
    val id: String,
    val name: String,
    val kind: GroupKind,
    val lightIds: List<String>,
    val groupedLightId: String?,
) {
    /** The keys ([HueCommand.key]) of every command a show here can send: one per light, one for the group. */
    val commandKeys: List<String>
        get() = lightIds.map { "${HueCommand.LIGHT}/$it" } +
            listOfNotNull(groupedLightId?.let { "${HueCommand.GROUPED_LIGHT}/$it" })

    /** Whether a light belongs to both places, as with a zone inside a room, or the whole home and any room. */
    fun sharesLightsWith(other: HueGroup): Boolean {
        val theirs = other.lightIds.toSet()
        return lightIds.any { it in theirs }
    }
}

/** What a bridge says about itself without being asked for a key. [bridgeId] is lowercase. */
data class BridgeConfig(
    val name: String,
    val bridgeId: String,
    val modelId: String?,
    val apiVersion: String?,
    val swVersion: String?,
)

/** A bridge seen on the network, not yet paired. */
data class DiscoveredBridge(
    val id: String,
    val host: String,
    val name: String?,
    val modelId: String?,
)

/**
 * The bridge this app is paired with. [fingerprint] is the SHA-256 of the certificate the bridge showed when
 * the user pressed its button; later connections accept that certificate and no other.
 */
data class PairedBridge(
    val id: String,
    val host: String,
    val name: String,
    val fingerprint: String,
)

/** One write to the bridge: `PUT /clip/v2/resource/<resource>/<id>` with [body] as JSON. */
data class HueCommand(
    val resource: String,
    val id: String,
    val body: Map<String, Any>,
) {
    val key: String get() = "$resource/$id"
    val isGroup: Boolean get() = resource == GROUPED_LIGHT

    /** This command with [newer]'s top-level settings laid over it. */
    fun mergedWith(newer: HueCommand): HueCommand {
        val merged = LinkedHashMap(body)
        merged.putAll(newer.body)
        return HueCommand(resource, id, merged)
    }

    companion object {
        const val LIGHT = "light"
        const val GROUPED_LIGHT = "grouped_light"
    }
}

/** Everything that can go wrong talking to a bridge, with a message fit to show the user. */
sealed class HueException(message: String, cause: Throwable? = null) : Exception(message, cause) {
    class LinkButtonNotPressed : HueException(L10n.hueErrorButtonNotPressed)

    class Unauthorized : HueException(L10n.hueErrorNotAccepted)

    class RateLimited : HueException(L10n.hueErrorBusy)

    class CertificateChanged : HueException(
        L10n.hueErrorWrongBridge,
    )

    class Unreachable(cause: Throwable? = null) : HueException(
        L10n.hueErrorUnreachable,
        cause,
    )

    class Api(val status: Int, message: String) : HueException(message)
}

/**
 * Cleans up a typed bridge address: trims it, drops a pasted scheme or path, and rejects anything that is not
 * a plain host name or IPv4 address.
 */
fun normaliseHost(raw: String): String? {
    val host = raw.trim().lowercase(Locale.ROOT)
        .removePrefix("https://")
        .removePrefix("http://")
        .substringBefore('/')
    if (host.isEmpty() || host.length > 253) return null
    val valid = host.all { it in 'a'..'z' || it in '0'..'9' || it == '.' || it == '-' }
    if (!valid || host.startsWith('.') || host.startsWith('-')) return null
    return host
}

/** Names sort the way people read them: ignoring case. */
internal fun sortKey(name: String): String = name.lowercase(Locale.ROOT)
