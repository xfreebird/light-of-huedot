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
    /**
     * The lamp is drifting through the colours of a scene by itself (`dynamics.status` is `dynamic_palette`),
     * which is how a bridge carries a show on (spec/on-the-bridge.md). A lamp that is off can still say so.
     */
    val drifts: Boolean = false,
    /** Whether the lamp can do that at all. */
    val canDrift: Boolean = true,
)

/**
 * A scene as the bridge describes it, as far as the app needs it: to find the one it keeps in a room, and to
 * see what a bridge that carried a show on is doing now (spec/on-the-bridge.md).
 */
data class HueScene(
    val id: String,
    /** The room or zone it belongs to. */
    val groupId: String,
    val name: String,
    /** What the app that made it wrote into it. The app's own scenes begin with `lohd.`. */
    val appdata: String?,
    /** `inactive`, `static` or `dynamic_palette`. */
    val active: String,
    /** The lights it sets. */
    val lightIds: List<String>,
)

enum class GroupKind { HOME, ROOM, ZONE }

/**
 * A set of lights a show can run on: a place. [groupedLightId] lets one command reach all of them at once.
 * A place belongs to one bridge, [bridgeId]; the bridge's answer does not say which, so whoever asked the
 * bridge fills it in.
 */
data class HueGroup(
    val id: String,
    val name: String,
    val kind: GroupKind,
    val lightIds: List<String>,
    val groupedLightId: String?,
    val bridgeId: String = "",
) {
    /** What identifies the place among the places of every paired bridge. */
    val key: String get() = PlaceKey.of(bridgeId, id)

    /** The keys ([HueCommand.key]) of every command a show here can send: one per light, one for the group. */
    val commandKeys: List<String>
        get() = lightIds.map { "${HueCommand.LIGHT}/$it" } +
            listOfNotNull(groupedLightId?.let { "${HueCommand.GROUPED_LIGHT}/$it" })

    /**
     * Whether a light belongs to both places, as with a zone inside a room, or the whole home and any room.
     * Places of different bridges never share one.
     */
    fun sharesLightsWith(other: HueGroup): Boolean {
        if (bridgeId != other.bridgeId) return false
        val theirs = other.lightIds.toSet()
        return lightIds.any { it in theirs }
    }
}

/**
 * What identifies a place (spec/bridges.md, section 2): the bridge's id together with the id the place has
 * on that bridge, written `<bridge>/<place>`. An identifier without a bridge is one kept from before the
 * app knew several bridges; it means that place on the bridge the app was paired with then.
 */
object PlaceKey {
    private const val SEPARATOR = '/'

    fun of(bridgeId: String, placeId: String): String =
        if (bridgeId.isEmpty()) placeId else "$bridgeId$SEPARATOR$placeId"

    /** The bridge a key names, or null when it names none. */
    fun bridgeOf(key: String): String? = key.substringBefore(SEPARATOR, "").takeIf { it.isNotEmpty() }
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

/**
 * One write to the bridge: `PUT /clip/v2/resource/<resource>/<id>` with [body] as JSON. A scene is also made
 * (`POST`, without an id) and deleted (`DELETE`), which [method] says.
 *
 * [slot] tells apart the requests about one thing that must not be folded into one while they wait: writing a
 * show into a scene and recalling that scene are two requests, and the bridge refuses them as one.
 */
data class HueCommand(
    val resource: String,
    val id: String,
    val body: Map<String, Any>,
    val method: String = PUT,
    val slot: String = "",
) {
    val key: String get() = if (slot.isEmpty()) "$resource/$id" else "$resource/$id#$slot"

    /**
     * Whether it counts against the bridge's budget for group commands, one a second: a command to a room, and
     * every request about a scene (spec/on-the-bridge.md, section 2).
     */
    val isGroup: Boolean get() = resource == GROUPED_LIGHT || resource == SCENE

    /** This command with [newer]'s top-level settings laid over it. */
    fun mergedWith(newer: HueCommand): HueCommand {
        val merged = LinkedHashMap(body)
        merged.putAll(newer.body)
        return HueCommand(resource, id, merged, newer.method, slot)
    }

    companion object {
        const val LIGHT = "light"
        const val GROUPED_LIGHT = "grouped_light"
        const val SCENE = "scene"

        const val PUT = "PUT"
        const val POST = "POST"
        const val DELETE = "DELETE"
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
