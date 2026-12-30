package com.lightofdot.app

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.playback.CarriedPlace
import com.lightofdot.app.playback.CarriedPlaces
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/**
 * What a device remembers about the places it handed over (spec/on-the-bridge.md, section 4): enough to put
 * the lights back whenever Stop comes, kept in a file of its own that no backup takes.
 */
class CarriedPlacesTest {

    @get:Rule
    val folder = TemporaryFolder()

    private val colour = HueLight(
        id = "light-1", name = "Floor lamp", deviceId = "device-1",
        supportsDimming = true, supportsColor = true, supportsColorTemperature = true,
        mirekMin = 153, mirekMax = 454,
        isOn = true, brightness = 42.5, x = 0.4321, y = 0.3456, mirek = null,
    )
    private val white = HueLight(
        id = "light-2", name = "Ceiling", deviceId = "device-2",
        supportsDimming = true, supportsColor = false, supportsColorTemperature = true,
        mirekMin = 153, mirekMax = 370,
        isOn = false, brightness = 80.0, x = null, y = null, mirek = 366,
    )

    private fun carried(place: String, startedAtMs: Long, mark: String = "aaaaaaaaaaa") = CarriedPlace(
        place = HueGroup(
            id = place, name = "Room $place", kind = GroupKind.ROOM,
            lightIds = listOf(colour.id, white.id), groupedLightId = "group-$place", bridgeId = "bridge-1",
        ),
        showId = "aurora",
        showName = "Aurora",
        placeName = "Room $place",
        mark = mark,
        sceneId = "scene-$place",
        startedAtMs = startedAtMs,
        lights = listOf(colour, white),
        replaced = listOf("ccccccccccc", "ddddddddddd"),
    )

    private fun store() = CarriedPlaces(File(folder.root, CarriedPlaces.FILE))

    @Test
    fun aPlaceIsReadBackAsItWasWritten() {
        val place = carried("one", startedAtMs = 1_700_000_000_000)
        store().add(listOf(place))

        // Another start of the app: nothing but the file.
        val read = store().load().single()

        assertEquals(place, read)
        // The lights are as they were before the show, also the one that was off and the one without a colour.
        assertEquals(listOf(colour, white), read.lights)
        assertFalse(read.lights[1].isOn)
        assertEquals(366, read.lights[1].mirek)
        assertEquals(null, read.lights[0].mirek)
        assertEquals(null, read.lights[1].x)
    }

    @Test
    fun aDemoPlaceKeepsItsDotsAndHasNoScene() {
        val dots = List(6) { "dot-$it" }
        val place = CarriedPlace(
            place = HueGroup("demo-room", "Demo room", GroupKind.ROOM, dots, groupedLightId = null, bridgeId = "demo"),
            showId = "custom-1",
            showName = "My show",
            placeName = "Demo room",
            mark = "",
            sceneId = null,
            startedAtMs = 5_000,
            lights = emptyList(),
            demo = true,
        )
        store().add(listOf(place))

        assertEquals(place, store().load().single())
    }

    @Test
    fun placesAreKeptInTheOrderTheirShowsStartedAndOneForEachPlace() {
        val store = store()
        store.add(listOf(carried("late", startedAtMs = 3_000), carried("early", startedAtMs = 1_000)))
        store.add(listOf(carried("between", startedAtMs = 2_000)))
        assertEquals(listOf("early", "between", "late"), store.load().map { it.place.id })

        // Handed over again, with another mark: the new record takes the place of the old one.
        store.add(listOf(carried("early", startedAtMs = 4_000, mark = "bbbbbbbbbbb")))

        assertEquals(listOf("between", "late", "early"), store.load().map { it.place.id })
        assertEquals("bbbbbbbbbbb", store.load().last().mark)
    }

    @Test
    fun forgettingTheLastPlaceLeavesNoFile() {
        val file = File(folder.root, CarriedPlaces.FILE)
        val store = CarriedPlaces(file)
        val one = carried("one", startedAtMs = 1_000)
        val two = carried("two", startedAtMs = 2_000)
        store.add(listOf(one, two))
        assertTrue(file.isFile)

        store.remove(listOf(one.key, "bridge-1/never-there"))
        assertEquals(listOf(two), store.load())

        store.remove(listOf(two.key))
        assertTrue(store.load().isEmpty())
        assertFalse(file.exists())
        // Nothing is left beside it either.
        assertTrue(folder.root.listFiles()!!.isEmpty())
    }

    @Test
    fun aFileThatCannotBeReadIsNothingRemembered() {
        val file = File(folder.root, CarriedPlaces.FILE)
        assertTrue(CarriedPlaces(file).load().isEmpty())

        file.writeText("not what the app wrote")
        assertTrue(CarriedPlaces(file).load().isEmpty())

        // One record that is whole between two that are not.
        CarriedPlaces(file).add(listOf(carried("one", startedAtMs = 1_000)))
        val whole = file.readText().trim().removePrefix("[").removeSuffix("]")
        file.writeText("""[{"place":"no-show"},$whole,7]""")
        assertEquals(listOf("one"), CarriedPlaces(file).load().map { it.place.id })
    }

    @Test
    fun theFileIsWhereNoBackupAndNoTransferTakesIt() {
        // The app keeps it in the folder the system leaves out of every backup. The rules for backups name
        // what is taken, one file of settings, and this file is not among it.
        for (name in listOf("backup_rules.xml", "data_extraction_rules.xml")) {
            val rules = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(RepoFiles.androidMain("res/xml/$name"))
            val included = rules.getElementsByTagName("include")
            for (i in 0 until included.length) {
                val include = included.item(i) as Element
                assertEquals("sharedpref", include.getAttribute("domain"))
                assertFalse(include.getAttribute("path").contains("carried"))
            }
        }
        val source = RepoFiles.androidMain("java/com/lightofdot/app/playback/CarriedPlaces.kt").readText()
        assertTrue(source.contains("noBackupFilesDir"))
    }
}
