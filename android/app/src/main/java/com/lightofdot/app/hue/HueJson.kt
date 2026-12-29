package com.lightofdot.app.hue

import com.lightofdot.app.l10n.L10n
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.math.BigDecimal
import java.util.Locale

/** Reading the bridge's answers and writing command bodies. No networking here, so it is easy to test. */
object HueJson {

    private val UNEXPECTED: String get() = L10n.hueErrorNotUnderstood

    /** `GET /api/0/config` */
    fun parseConfig(text: String): BridgeConfig = parsing {
        val root = JSONObject(text)
        val bridgeId = string(root, "bridgeid")
            ?: throw HueException.Api(0, L10n.hueErrorNotABridge)
        BridgeConfig(
            name = string(root, "name") ?: L10n.hueBridge,
            bridgeId = bridgeId.lowercase(Locale.ROOT),
            modelId = string(root, "modelid"),
            apiVersion = string(root, "apiversion"),
            swVersion = string(root, "swversion"),
        )
    }

    /**
     * `POST /api`: returns the new application key, or throws [HueException.LinkButtonNotPressed] while the
     * bridge is still waiting for its button.
     */
    fun parsePairing(text: String): String = parsing {
        val items = JSONArray(text)
        for (i in 0 until items.length()) {
            val item = items.optJSONObject(i) ?: continue
            val key = item.optJSONObject("success")?.let { string(it, "username") }
            if (key != null) return@parsing key
            val error = item.optJSONObject("error")
            if (error != null) {
                if (error.optInt("type") == 101) throw HueException.LinkButtonNotPressed()
                throw HueException.Api(
                    error.optInt("type"),
                    string(error, "description") ?: L10n.hueErrorRefusedRequest,
                )
            }
        }
        throw HueException.Api(0, UNEXPECTED)
    }

    /** `GET /clip/v2/resource/light` */
    fun parseLights(text: String): List<HueLight> = parsing {
        val data = JSONObject(text).optJSONArray("data") ?: return@parsing emptyList()
        val lights = ArrayList<HueLight>(data.length())
        for (i in 0 until data.length()) {
            val item = data.optJSONObject(i) ?: continue
            val id = string(item, "id") ?: continue
            val dimming = item.optJSONObject("dimming")
            val color = item.optJSONObject("color")
            val xy = color?.optJSONObject("xy")
            val temperature = item.optJSONObject("color_temperature")
            val schema = temperature?.optJSONObject("mirek_schema")
            val dynamics = item.optJSONObject("dynamics")
            val canDo = dynamics?.optJSONArray("status_values")
            lights += HueLight(
                id = id,
                name = item.optJSONObject("metadata")?.let { string(it, "name") } ?: L10n.hueLight,
                deviceId = item.optJSONObject("owner")?.let { string(it, "rid") } ?: "",
                supportsDimming = dimming != null,
                supportsColor = color != null,
                supportsColorTemperature = temperature != null,
                mirekMin = schema?.optInt("mirek_minimum", 153) ?: 153,
                mirekMax = schema?.optInt("mirek_maximum", 500) ?: 500,
                isOn = item.optJSONObject("on")?.optBoolean("on", false) ?: false,
                brightness = dimming?.optDouble("brightness", 0.0) ?: 0.0,
                x = number(xy, "x"),
                y = number(xy, "y"),
                mirek = if (temperature == null || temperature.isNull("mirek")) null else temperature.optInt("mirek"),
                drifts = dynamics?.let { string(it, "status") } == DRIFTING,
                // A bridge that does not list what a lamp can do is taken to mean what it does for colours.
                canDrift = if (canDo != null) (0 until canDo.length()).any { canDo.optString(it) == DRIFTING } else color != null,
            )
        }
        lights
    }

    /** `GET /clip/v2/resource/scene` */
    fun parseScenes(text: String): List<HueScene> = parsing {
        val data = JSONObject(text).optJSONArray("data") ?: return@parsing emptyList()
        val scenes = ArrayList<HueScene>(data.length())
        for (i in 0 until data.length()) {
            val item = data.optJSONObject(i) ?: continue
            val id = string(item, "id") ?: continue
            val metadata = item.optJSONObject("metadata")
            val lightIds = ArrayList<String>()
            val actions = item.optJSONArray("actions")
            for (a in 0 until (actions?.length() ?: 0)) {
                val target = actions?.optJSONObject(a)?.optJSONObject("target") ?: continue
                if (string(target, "rtype") == HueCommand.LIGHT) string(target, "rid")?.let { lightIds += it }
            }
            scenes += HueScene(
                id = id,
                groupId = item.optJSONObject("group")?.let { string(it, "rid") } ?: "",
                name = metadata?.let { string(it, "name") } ?: "",
                appdata = metadata?.let { string(it, "appdata") },
                active = item.optJSONObject("status")?.let { string(it, "active") } ?: "inactive",
                lightIds = lightIds,
            )
        }
        scenes
    }

    /** What a lamp and a scene report while the lamps drift through the scene's colours by themselves. */
    const val DRIFTING = "dynamic_palette"

    /** The lights a show may drive: dimmable ones, A–Z. On/off-only plugs are never touched. */
    fun showLights(lights: List<HueLight>): List<HueLight> =
        lights.filter { it.supportsDimming }.sortedWith(compareBy({ sortKey(it.name) }, { it.id }))

    /**
     * Turns the bridge's rooms, zones and home into the list the user picks from: "All lights" first, then
     * rooms A–Z, then zones A–Z. Groups without a single dimmable light are left out.
     */
    fun buildGroups(lights: List<HueLight>, roomsText: String, zonesText: String, homeText: String?): List<HueGroup> =
        parsing {
            val show = showLights(lights)
            if (show.isEmpty()) return@parsing emptyList()
            val groups = ArrayList<HueGroup>()
            val home = homeText?.let { JSONObject(it).optJSONArray("data")?.optJSONObject(0) }
            groups += HueGroup(
                id = "home",
                name = L10n.hueAllLights,
                kind = GroupKind.HOME,
                lightIds = show.map { it.id },
                groupedLightId = home?.let { groupedLight(it) },
            )
            groups += parseGroups(roomsText, GroupKind.ROOM, show)
            groups += parseGroups(zonesText, GroupKind.ZONE, show)
            groups
        }

    private fun parseGroups(text: String, kind: GroupKind, show: List<HueLight>): List<HueGroup> {
        val data = JSONObject(text).optJSONArray("data") ?: return emptyList()
        val groups = ArrayList<HueGroup>()
        for (i in 0 until data.length()) {
            val item = data.optJSONObject(i) ?: continue
            val id = string(item, "id") ?: continue
            // Rooms list the devices in them; zones list lights directly.
            val wanted = if (kind == GroupKind.ROOM) "device" else "light"
            val members = HashSet<String>()
            val children = item.optJSONArray("children")
            if (children != null) {
                for (c in 0 until children.length()) {
                    val child = children.optJSONObject(c) ?: continue
                    if (string(child, "rtype") == wanted) string(child, "rid")?.let { members += it }
                }
            }
            val lightIds = show
                .filter { if (kind == GroupKind.ROOM) it.deviceId in members else it.id in members }
                .map { it.id }
            if (lightIds.isEmpty()) continue
            groups += HueGroup(
                id = id,
                name = item.optJSONObject("metadata")?.let { string(it, "name") }
                    ?: if (kind == GroupKind.ROOM) L10n.placeRoom else L10n.placeZone,
                kind = kind,
                lightIds = lightIds,
                groupedLightId = groupedLight(item),
            )
        }
        return groups.sortedWith(compareBy({ sortKey(it.name) }, { it.id }))
    }

    private fun groupedLight(item: JSONObject): String? {
        val services = item.optJSONArray("services") ?: return null
        for (i in 0 until services.length()) {
            val service = services.optJSONObject(i) ?: continue
            if (string(service, "rtype") == HueCommand.GROUPED_LIGHT) return string(service, "rid")
        }
        return null
    }

    /** `GET https://discovery.meethue.com/` → pairs of bridge id (lowercase) and local IP address. */
    fun parseCloudDiscovery(text: String): List<Pair<String, String>> = parsing {
        val items = JSONArray(text)
        val bridges = ArrayList<Pair<String, String>>()
        for (i in 0 until items.length()) {
            val item = items.optJSONObject(i) ?: continue
            val id = string(item, "id") ?: continue
            val address = string(item, "internalipaddress") ?: continue
            bridges += id.lowercase(Locale.ROOT) to address
        }
        bridges
    }

    /** The first error text in a CLIP v2 answer, if there is one. */
    fun errorDescription(text: String): String? = try {
        JSONObject(text).optJSONArray("errors")?.optJSONObject(0)?.let { string(it, "description") }
    } catch (e: JSONException) {
        null
    }

    /** Writes maps, lists, strings, numbers and booleans as compact JSON, keeping map order. */
    fun encode(value: Any?): String = StringBuilder().also { write(it, value) }.toString()

    private fun write(out: StringBuilder, value: Any?) {
        when (value) {
            null -> out.append("null")
            is Boolean -> out.append(value.toString())
            is Int, is Long, is Short, is Byte -> out.append(value.toString())
            is Number -> {
                val number = value.toDouble()
                require(number.isFinite()) { "JSON cannot hold $number" }
                out.append(BigDecimal.valueOf(number).toPlainString())
            }
            is String -> out.append(JSONObject.quote(value))
            is Map<*, *> -> {
                out.append('{')
                var first = true
                for ((name, item) in value) {
                    if (!first) out.append(',')
                    first = false
                    out.append(JSONObject.quote(name.toString())).append(':')
                    write(out, item)
                }
                out.append('}')
            }
            is Iterable<*> -> {
                out.append('[')
                var first = true
                for (item in value) {
                    if (!first) out.append(',')
                    first = false
                    write(out, item)
                }
                out.append(']')
            }
            else -> out.append(JSONObject.quote(value.toString()))
        }
    }

    /** A string field, or null when it is missing or JSON null. */
    private fun string(source: JSONObject, name: String): String? =
        if (source.isNull(name)) null else source.optString(name).takeIf { it.isNotEmpty() }

    private fun number(source: JSONObject?, name: String): Double? {
        if (source == null || source.isNull(name)) return null
        val value = source.optDouble(name)
        return if (value.isNaN()) null else value
    }

    private inline fun <T> parsing(block: () -> T): T = try {
        block()
    } catch (e: JSONException) {
        throw HueException.Api(0, UNEXPECTED)
    }
}
