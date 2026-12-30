package com.lightofdot.app.playback

import android.content.Context
import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.HueJson
import com.lightofdot.app.hue.HueLight
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.IOException

/**
 * A place whose show the app handed over, and that a bridge carries on by itself (spec/on-the-bridge.md,
 * section 4): the place, the show, the mark the show was put into the scene with, when it started, and how
 * the lights were before any show, so that Stop can put them back whenever it comes.
 *
 * In demo mode there is no bridge to carry anything. A place is remembered all the same, so that a show that
 * was playing when the app was left is playing when the app is back; then [demo] is true and there is no
 * scene.
 */
data class CarriedPlace(
    val place: HueGroup,
    val showId: String,
    /** The show's name when it was handed over, for when the app has to name it without its screens. */
    val showName: String,
    /** What the place is called where it stands by itself. */
    val placeName: String,
    val mark: String,
    /** The scene that was recalled. Null in demo mode. */
    val sceneId: String?,
    /** When the show started, on the wall clock. */
    val startedAtMs: Long,
    /** The lights of the place, in its order, as they were before any show. */
    val lights: List<HueLight>,
    val demo: Boolean = false,
    /** The marks [mark] took the place of, which the bridge may still show. Older versions wrote none. */
    val replaced: List<String> = emptyList(),
) {
    val key: String get() = place.key
}

/**
 * What this device handed over, kept on the device: one small file in the part of the app's storage that the
 * system never backs up and never moves to another phone ([Context.getNoBackupFilesDir]). It names bridges,
 * rooms and lights, and it is of no use anywhere else.
 *
 * It is read and written on the main thread, a few hundred bytes for each place.
 */
class CarriedPlaces(private val file: File) {

    constructor(context: Context) : this(File(context.applicationContext.noBackupFilesDir, FILE))

    /** The places a bridge carries, in the order their shows were started. What cannot be read is left out. */
    fun load(): List<CarriedPlace> {
        val text = try {
            if (file.isFile) file.readText() else return emptyList()
        } catch (e: IOException) {
            return emptyList()
        }
        val items = try {
            JSONArray(text)
        } catch (e: JSONException) {
            return emptyList()
        }
        val places = ArrayList<CarriedPlace>()
        for (i in 0 until items.length()) {
            val place = items.optJSONObject(i)?.let { read(it) } ?: continue
            if (places.none { it.key == place.key }) places += place
        }
        return places.sortedBy { it.startedAtMs }
    }

    /** Remembers these places, each in place of what was kept for the same place. */
    fun add(places: Collection<CarriedPlace>) {
        if (places.isEmpty()) return
        val keys = places.map { it.key }.toSet()
        save(load().filter { it.key !in keys } + places)
    }

    /** Forgets the places with these keys ([CarriedPlace.key]). */
    fun remove(keys: Collection<String>) {
        if (keys.isEmpty()) return
        val all = load()
        val left = all.filter { it.key !in keys }
        if (left.size != all.size) save(left)
    }

    private fun save(places: List<CarriedPlace>) {
        if (places.isEmpty()) {
            file.delete()
            return
        }
        // Written beside the file and moved over it, so that a half-written file is never what is read.
        val incoming = File(file.parentFile, file.name + INCOMING)
        try {
            file.parentFile?.mkdirs()
            incoming.writeText(HueJson.encode(places.map { write(it) }))
            if (!incoming.renameTo(file)) {
                file.delete()
                incoming.renameTo(file)
            }
        } catch (e: IOException) {
            incoming.delete()
        }
    }

    companion object {
        const val FILE = "carried_places.json"
        private const val INCOMING = ".incoming"

        internal fun write(place: CarriedPlace): Map<String, Any?> = linkedMapOf(
            "bridge" to place.place.bridgeId,
            "place" to place.place.id,
            "name" to place.place.name,
            "kind" to place.place.kind.name,
            "group" to place.place.groupedLightId,
            "show" to place.showId,
            "showName" to place.showName,
            "placeName" to place.placeName,
            "mark" to place.mark,
            "scene" to place.sceneId,
            "started" to place.startedAtMs,
            "demo" to place.demo,
            "replaced" to place.replaced,
            // In demo mode a place has dots and no lights: only what they are called is kept.
            "dots" to place.place.lightIds,
            "lights" to place.lights.map { light ->
                linkedMapOf(
                    "id" to light.id,
                    "name" to light.name,
                    "device" to light.deviceId,
                    "dims" to light.supportsDimming,
                    "colour" to light.supportsColor,
                    "white" to light.supportsColorTemperature,
                    "mirekMin" to light.mirekMin,
                    "mirekMax" to light.mirekMax,
                    "on" to light.isOn,
                    "brightness" to light.brightness,
                    "x" to light.x,
                    "y" to light.y,
                    "mirek" to light.mirek,
                )
            },
        )

        internal fun read(item: JSONObject): CarriedPlace? {
            val id = item.optString("place").takeIf { it.isNotEmpty() } ?: return null
            val showId = item.optString("show").takeIf { it.isNotEmpty() } ?: return null
            val kind = GroupKind.entries.firstOrNull { it.name == item.optString("kind") } ?: return null
            val lights = ArrayList<HueLight>()
            val lightItems = item.optJSONArray("lights")
            for (i in 0 until (lightItems?.length() ?: 0)) {
                val light = lightItems?.optJSONObject(i) ?: continue
                val lightId = light.optString("id").takeIf { it.isNotEmpty() } ?: continue
                lights += HueLight(
                    id = lightId,
                    name = light.optString("name"),
                    deviceId = light.optString("device"),
                    supportsDimming = light.optBoolean("dims", true),
                    supportsColor = light.optBoolean("colour", false),
                    supportsColorTemperature = light.optBoolean("white", false),
                    mirekMin = light.optInt("mirekMin", 153),
                    mirekMax = light.optInt("mirekMax", 500),
                    isOn = light.optBoolean("on", false),
                    brightness = light.optDouble("brightness", 0.0).takeIf { it.isFinite() } ?: 0.0,
                    x = number(light, "x"),
                    y = number(light, "y"),
                    mirek = if (light.isNull("mirek")) null else light.optInt("mirek"),
                )
            }
            val dots = ArrayList<String>()
            val dotItems = item.optJSONArray("dots")
            for (i in 0 until (dotItems?.length() ?: 0)) dotItems?.optString(i)?.takeIf { it.isNotEmpty() }?.let { dots += it }
            val replaced = ArrayList<String>()
            val oldMarks = item.optJSONArray("replaced")
            for (i in 0 until (oldMarks?.length() ?: 0)) oldMarks?.optString(i)?.takeIf { it.isNotEmpty() }?.let { replaced += it }
            val name = item.optString("name")
            return CarriedPlace(
                place = HueGroup(
                    id = id,
                    name = name,
                    kind = kind,
                    lightIds = dots.ifEmpty { lights.map { it.id } },
                    groupedLightId = if (item.isNull("group")) null else item.optString("group").takeIf { it.isNotEmpty() },
                    bridgeId = item.optString("bridge"),
                ),
                showId = showId,
                showName = item.optString("showName").ifEmpty { showId },
                placeName = item.optString("placeName").ifEmpty { name },
                mark = item.optString("mark"),
                sceneId = if (item.isNull("scene")) null else item.optString("scene").takeIf { it.isNotEmpty() },
                startedAtMs = item.optLong("started", 0L),
                lights = lights,
                demo = item.optBoolean("demo", false),
                replaced = replaced,
            )
        }

        private fun number(source: JSONObject, name: String): Double? {
            if (source.isNull(name)) return null
            val value = source.optDouble(name)
            return if (value.isNaN()) null else value
        }
    }
}
