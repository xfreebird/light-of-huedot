package com.lightofdot.app

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueJson
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.hue.HueScene
import com.lightofdot.app.playback.OnTheBridge
import com.lightofdot.app.playback.OnTheBridge.isOurs
import com.lightofdot.app.shows.BridgeColour
import com.lightofdot.app.shows.BridgeShow
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.random.Random

/**
 * The words the app and a bridge exchange so that a show goes on without the app (spec/on-the-bridge.md):
 * the scene and its requests, and the decision the app makes when it runs again, with the cases of
 * `spec/on-the-bridge-vectors.json` that every app runs.
 */
class OnTheBridgeTest {

    private val vectors = JSONObject(File(RepoFiles.root, "spec/on-the-bridge-vectors.json").readText())

    private fun light(id: String, colour: Boolean = true) = HueLight(
        id = id, name = "Lamp $id", deviceId = "device-$id",
        supportsDimming = true, supportsColor = colour, supportsColorTemperature = !colour,
        isOn = true, brightness = 50.0, x = if (colour) 0.4 else null, y = if (colour) 0.4 else null,
    )

    private val show = BridgeShow(
        colours = listOf(BridgeColour(216.0, 0.8, 0.7), BridgeColour(36.0, 0.9, 0.9)),
        speed = 0.6,
    )

    private fun xy(colour: BridgeColour): Map<String, Any> {
        val point = DotColor.toXy(DotColor.hsv(colour.hue / 360.0, colour.saturation, 1.0))
        return mapOf("xy" to mapOf("x" to point.x, "y" to point.y))
    }

    // region Two devices, one room: the shared cases

    @Test
    fun whetherAPlaceGivesWayIsDecidedAsEveryAppDecidesIt() {
        val cases = JSONObject(File(RepoFiles.root, "spec/two-devices-vectors.json").readText()).getJSONArray("cases")
        assertTrue("The file has cases", cases.length() >= 10)
        fun strings(from: JSONObject, key: String) = from.getJSONArray(key).let { all -> List(all.length()) { all.getString(it) } }
        fun marks(from: JSONObject, key: String) = from.getJSONObject(key).let { all -> all.keys().asSequence().associateWith { all.getString(it) } }
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("name")
            val given = case.getJSONArray("scenes")
            val scenes = List(given.length()) { index ->
                val scene = given.getJSONObject(index)
                HueScene(scene.getString("id"), "a room", "A scene", scene.getString("appdata"), "inactive", strings(scene, "lights"))
            }

            val look = OnTheBridge.look(
                lights = strings(case, "lights").toSet(),
                ownScenes = strings(case, "ownScenes").toSet(),
                written = marks(case, "written"),
                marksOfThisRun = strings(case, "marksOfThisRun").toSet(),
                remembered = if (case.isNull("remembered")) null else marks(case, "remembered"),
                scenes = scenes,
            )

            assertEquals(name, case.getBoolean("givesWay"), look.givesWay)
            // Every scene that counts is remembered, and no other.
            assertTrue(name, look.remembered.keys.all { id -> scenes.single { it.id == id }.isOurs })
        }
    }

    // endregion

    // region Taking over: the shared cases

    @Test
    fun whatBecameOfAPlaceIsDecidedAsEveryAppDecidesIt() {
        val cases = vectors.getJSONArray("cases")
        assertTrue("The file has cases", cases.length() >= 16)
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("name")
            val scene = if (case.isNull("scene")) {
                null
            } else {
                val given = case.getJSONObject("scene")
                OnTheBridge.SceneNow(given.getString("appdata"), given.getString("active"))
            }
            val given = case.getJSONArray("lights")
            val lights = List(given.length()) { l ->
                val one = given.getJSONObject(l)
                OnTheBridge.LightNow(one.getBoolean("on"), one.getBoolean("drifts"), one.getBoolean("can"))
            }
            val expect = case.getJSONObject("expect")
            val still = expect.getJSONArray("still")

            val decided = OnTheBridge.takeOver(case.getString("mark"), scene, case.getBoolean("other"), lights)

            assertEquals(name, expect.getString("result"), if (decided.playing) "playing" else "over")
            assertEquals("$name: the lights to still", List(still.length()) { still.getInt(it) }, decided.still)
        }
    }

    @Test
    fun theDecisionIsReadFromTheTwoAnswersOfTheBridge() {
        val mark = "k3v9x0a7q2m"
        val before = listOf(light("a"), light("b"))
        fun scene(id: String, group: String, appdata: String?, active: String, vararg lights: String) =
            HueScene(id, group, "A scene", appdata, active, lights.toList())
        val drifting = before.map { it.copy(drifts = true) }

        // Its scene plays.
        val ours = scene("s1", "room", "lohd.$mark", "dynamic_palette", "a", "b")
        assertTrue(OnTheBridge.takeOver(mark, "room", before, listOf(ours), drifting).playing)

        // The app's scene of another room does not count, whatever it does.
        val elsewhere = scene("s0", "hall", "lohd.zzzzzzzzzzz", "dynamic_palette", "x")
        assertTrue(OnTheBridge.takeOver(mark, "room", before, listOf(elsewhere, ours), drifting).playing)

        // Another device put its own show into the scene.
        val theirs = ours.copy(appdata = "lohd.another0000")
        assertEquals(OnTheBridge.TakeOver(playing = false), OnTheBridge.takeOver(mark, "room", before, listOf(theirs), drifting))

        // Someone recalled another scene of the room that drifts.
        val stopped = ours.copy(active = "inactive")
        val other = scene("s9", "room", null, "dynamic_palette", "b")
        assertEquals(
            OnTheBridge.TakeOver(playing = false),
            OnTheBridge.takeOver(mark, "room", before, listOf(stopped, other), drifting),
        )

        // The room was switched off and on again: the lights went back to drifting.
        assertTrue(OnTheBridge.takeOver(mark, "room", before, listOf(stopped), drifting).playing)

        // One light was switched off and still drifts inside; the other was given a colour by someone.
        val now = listOf(before[0].copy(isOn = false, drifts = true), before[1].copy(drifts = false))
        assertEquals(
            OnTheBridge.TakeOver(playing = false, still = listOf(0)),
            OnTheBridge.takeOver(mark, "room", before, listOf(stopped), now),
        )

        // The scene is gone and a light the bridge no longer has counts as off.
        assertEquals(
            OnTheBridge.TakeOver(playing = false, still = listOf(1)),
            OnTheBridge.takeOver(mark, "room", before, emptyList(), listOf(drifting[1])),
        )
    }

    // endregion

    // region The scene

    @Test
    fun aMarkIsElevenCharactersAndNewEachTime() {
        val marks = List(200) { OnTheBridge.newMark() }
        for (mark in marks) {
            assertEquals(11, mark.length)
            assertTrue(mark, mark.all { it in 'a'..'z' || it in '0'..'9' })
        }
        assertEquals(marks.size, marks.toSet().size)
        assertNotEquals(OnTheBridge.newMark(Random(1)), OnTheBridge.newMark(Random(2)))
        assertEquals("lohd.k3v9x0a7q2m", OnTheBridge.appdata("k3v9x0a7q2m"))
    }

    @Test
    fun aSceneIsTheAppsOwnWhenItsAppdataBeginsWithLohd() {
        fun scene(id: String, group: String, appdata: String?) = HueScene(id, group, "Light of Huedot", appdata, "inactive", emptyList())
        val scenes = listOf(
            scene("s5", "room", "lohd.bbbbbbbbbbb"),
            scene("s3", "room", null),
            scene("s2", "room", "another app"),
            scene("s4", "room", "lohd.aaaaaaaaaaa"),
            scene("s1", "hall", "lohd.ccccccccccc"),
        )
        assertEquals(listOf(true, false, false, true, true), scenes.map { it.isOurs })
        // Of several in one room, the one whose id comes first in order.
        assertEquals("s4", OnTheBridge.sceneOf("room", scenes)?.id)
        assertEquals(listOf("s4", "s5"), OnTheBridge.oursOf("room", scenes).map { it.id })
        assertEquals("s1", OnTheBridge.sceneOf("hall", scenes)?.id)
        assertNull(OnTheBridge.sceneOf("attic", scenes))
    }

    @Test
    fun aShowIsWrittenIntoTheSceneInOneRequest() {
        val lights = listOf(light("a"), light("b"), light("c"), light("w", colour = false))

        val command = OnTheBridge.write("scene-1", lights, show, "k3v9x0a7q2m")

        assertEquals(HueCommand.SCENE, command.resource)
        assertEquals("scene-1", command.id)
        assertEquals(HueCommand.PUT, command.method)
        assertTrue("A request about a scene counts as a group command", command.isGroup)
        assertEquals(setOf("actions", "palette", "speed", "metadata"), command.body.keys)

        // The mean brightness of the colours, for every light and for the scene.
        val mean = 80.0
        val actions = command.body["actions"] as List<*>
        assertEquals(
            listOf(
                // Light number k starts from colour number k modulo their count.
                action("a", mean, xy(show.colours[0])),
                action("b", mean, xy(show.colours[1])),
                action("c", mean, xy(show.colours[0])),
                // A light without colour gets the brightness alone.
                action("w", mean, null),
            ),
            actions,
        )
        assertEquals(
            mapOf(
                "color" to listOf(
                    mapOf("color" to xy(show.colours[0]), "dimming" to mapOf("brightness" to 70.0)),
                    mapOf("color" to xy(show.colours[1]), "dimming" to mapOf("brightness" to 90.0)),
                ),
                "dimming" to listOf(mapOf("brightness" to mean)),
                "color_temperature" to emptyList<Any>(),
                "effects" to emptyList<Any>(),
            ),
            command.body["palette"],
        )
        // Not the pace itself: at a low speed the lights seem to stand still.
        assertEquals(0.813, command.body["speed"])
        assertEquals(mapOf("name" to "Light of Huedot", "appdata" to "lohd.k3v9x0a7q2m"), command.body["metadata"])
        // It is JSON the bridge can read.
        assertEquals(4, JSONObject(HueJson.encode(command.body)).getJSONArray("actions").length())
    }

    private fun action(lightId: String, brightness: Double, colour: Map<String, Any>?): Map<String, Any> {
        val action = LinkedHashMap<String, Any>()
        action["on"] = mapOf("on" to true)
        action["dimming"] = mapOf("brightness" to brightness)
        if (colour != null) action["color"] = colour
        return mapOf("target" to mapOf("rid" to lightId, "rtype" to "light"), "action" to action)
    }

    @Test
    fun makingTheSceneIsTheSameContentWithItsGroup() {
        val lights = listOf(light("a"), light("b"))

        val room = OnTheBridge.make("room-1", GroupKind.ROOM, lights, show, "k3v9x0a7q2m")
        val zone = OnTheBridge.make("zone-1", GroupKind.ZONE, lights, show, "k3v9x0a7q2m")

        assertEquals(HueCommand.POST, room.method)
        assertEquals(HueCommand.SCENE, room.resource)
        assertEquals("", room.id)
        assertEquals(mapOf("rid" to "room-1", "rtype" to "room"), room.body["group"])
        assertEquals(mapOf("rid" to "zone-1", "rtype" to "zone"), zone.body["group"])
        assertEquals(false, room.body["auto_dynamic"])
        val written = OnTheBridge.write("any", lights, show, "k3v9x0a7q2m").body
        assertEquals(written, room.body.filterKeys { it != "group" && it != "auto_dynamic" })
        // Two rooms are made by two requests: neither is folded into the other while they wait.
        assertNotEquals(room.key, zone.key)
    }

    @Test
    fun handingOverIsOneRequestWithTheRecallAndNothingElse() {
        val recall = OnTheBridge.handOver("scene-1")

        assertEquals(HueCommand.PUT, recall.method)
        assertEquals("scene", recall.resource)
        assertEquals("scene-1", recall.id)
        assertEquals(mapOf("recall" to mapOf("action" to "dynamic_palette", "duration" to 2000)), recall.body)
        assertEquals("""{"recall":{"action":"dynamic_palette","duration":2000}}""", HueJson.encode(recall.body))
        // Writing the show and recalling it are two requests: the bridge refuses them as one.
        assertNotEquals(recall.key, OnTheBridge.write("scene-1", listOf(light("a")), show, "k3v9x0a7q2m").key)
    }

    @Test
    fun stoppingWithoutPuttingBackRecallsTheSceneAsItStands() {
        val still = OnTheBridge.still("scene-1")

        assertEquals(HueCommand.PUT, still.method)
        assertEquals(mapOf("recall" to mapOf("action" to "static")), still.body)
        assertEquals("""{"recall":{"action":"static"}}""", HueJson.encode(still.body))

        val delete = OnTheBridge.delete("scene-1")
        assertEquals(HueCommand.DELETE, delete.method)
        assertEquals("scene-1", delete.id)
        assertFalse(delete.key == still.key)
    }

    // endregion
}
