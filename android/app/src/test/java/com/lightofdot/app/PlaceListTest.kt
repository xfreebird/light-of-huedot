package com.lightofdot.app

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.PlaceKey
import com.lightofdot.app.playback.BridgePlaces
import com.lightofdot.app.playback.PlaceFound
import com.lightofdot.app.playback.PlaceInfo
import com.lightofdot.app.playback.PlaceList
import com.lightofdot.app.playback.find
import com.lightofdot.app.playback.named
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The places of several bridges as one list (spec/bridges.md, sections 2 and 5): what identifies a place,
 * what it is called, which one is the current place, and which one a request from outside means by a name.
 */
class PlaceListTest {

    private val hallId = "001788fffe1a2b3c"
    private val gardenId = "001788fffe4d5e6f"

    private fun place(id: String, name: String, kind: GroupKind = GroupKind.ROOM, lights: Int = 2) = HueGroup(
        id = id,
        name = name,
        kind = kind,
        lightIds = List(lights) { "$id-lamp-${it + 1}" },
        groupedLightId = "group-$id",
    )

    /** What a bridge lists: all its lights first, then its rooms and its zones. */
    private fun home() = place("home", "All lights", GroupKind.HOME, lights = 5)

    private val hall = BridgePlaces(
        id = hallId,
        name = "Bridge in the hall",
        places = listOf(home(), place("r1", "Kitchen"), place("r2", "Living room"), place("z1", "Reading corner", GroupKind.ZONE)),
    )
    private val garden = BridgePlaces(
        id = gardenId,
        name = "Garden house",
        places = listOf(home(), place("r1", "Kitchen"), place("r7", "Shed")),
    )

    private fun infos(list: PlaceList, current: String?, former: String? = null): List<PlaceInfo> =
        list.infos(currentKey = current, formerBridgeId = former) { it.lightIds.size }

    // region What identifies a place

    @Test
    fun aPlaceIsItsBridgeTogetherWithItsIdOnThatBridge() {
        assertEquals("$hallId/r1", PlaceKey.of(hallId, "r1"))
        assertEquals(hallId, PlaceKey.bridgeOf("$hallId/r1"))
        // An identifier from before there could be several bridges names none.
        assertNull(PlaceKey.bridgeOf("r1"))
        assertEquals("r1", PlaceKey.of("", "r1"))

        val list = PlaceList(listOf(hall, garden))
        val kitchens = list.all.filter { it.id == "r1" }

        // Both bridges call a room "r1". They are two places.
        assertEquals(listOf("$hallId/r1", "$gardenId/r1"), kitchens.map { it.key })
        assertEquals(list.all.size, list.all.map { it.key }.toSet().size)
        assertEquals("Kitchen", list.place("$gardenId/r1")?.name)
        assertEquals(gardenId, list.place("$gardenId/r1")?.bridgeId)
        assertNull(list.place("r1"))
        assertNull(list.place("$gardenId/r2"))
        assertNull(list.place(null))
    }

    @Test
    fun placesOfDifferentBridgesShareNoLight() {
        val same = listOf("lamp-1", "lamp-2")
        val here = HueGroup("r1", "Kitchen", GroupKind.ROOM, same, "g", bridgeId = hallId)
        val there = HueGroup("r1", "Kitchen", GroupKind.ROOM, same, "g", bridgeId = gardenId)
        val alsoHere = HueGroup("z1", "Counter", GroupKind.ZONE, listOf("lamp-2"), null, bridgeId = hallId)

        // The same ids on another bridge are other lights.
        assertFalse(here.sharesLightsWith(there))
        assertTrue(here.sharesLightsWith(alsoHere))
        assertNotEquals(here.key, there.key)
    }

    // endregion

    // region With one bridge everything is as it was

    @Test
    fun withOneBridgeNothingNamesIt() {
        val list = PlaceList(listOf(hall))

        assertFalse(list.several)
        assertNull(list.bridgeName(hallId))
        assertEquals(listOf("All lights", "Kitchen", "Living room", "Reading corner"), list.all.map { it.name })
        assertEquals(list.all.map { it.name }, list.all.map { list.nameAlone(it) })

        val told = infos(list, current = "$hallId/r2")
        assertTrue(told.all { it.bridgeName == null })
        assertEquals(told.map { it.name }, told.map { it.nameAlone })
        assertEquals("Living room", told.single { it.current }.name)
    }

    // endregion

    // region With several bridges

    @Test
    fun thePlacesAreListedBridgeByBridgeInTheOrderTheBridgesWerePaired() {
        val list = PlaceList(listOf(garden, hall))

        assertTrue(list.several)
        assertEquals(listOf("Garden house", "Bridge in the hall"), list.sections.map { it.name })
        assertEquals(listOf(gardenId, hallId), list.sections.map { it.bridgeId })
        assertEquals(listOf("Garden house", "Kitchen", "Shed"), list.sections[0].places.map { it.name })
        assertEquals(list.sections.flatMap { it.places }, list.all)
        assertEquals("Garden house", list.bridgeName(gardenId))
    }

    @Test
    fun thePlaceForAllTheLightsOfABridgeIsNamedAfterTheBridge() {
        val list = PlaceList(listOf(hall, garden))

        val homes = list.all.filter { it.kind == GroupKind.HOME }

        assertEquals(listOf("Bridge in the hall", "Garden house"), homes.map { it.name })
        assertEquals(listOf("$hallId/home", "$gardenId/home"), homes.map { it.key })
        assertEquals("Garden house", list.nameAlone(homes[1]))
        // Also for a show that still plays there while the bridge lists no places.
        val silent = PlaceList(listOf(hall, garden.copy(places = emptyList())))
        assertEquals("Garden house", silent.nameAlone(home().copy(bridgeId = gardenId)))
    }

    @Test
    fun twoBridgesOfTheSameNameAreWrittenWithTheEndOfTheirIds() {
        val names = PlaceList.bridgeNames(
            listOf(hallId to "Hue Bridge", gardenId to "Hue Bridge", "001788fffe778899" to "Attic"),
        )

        assertEquals("Hue Bridge · 1A2B3C", names[hallId])
        assertEquals("Hue Bridge · 4D5E6F", names[gardenId])
        assertEquals("Attic", names["001788fffe778899"])

        // Capitals do not make two names.
        val list = PlaceList(listOf(hall.copy(name = "Hue Bridge"), garden.copy(name = "hue bridge")))
        assertEquals(listOf("Hue Bridge · 1A2B3C", "hue bridge · 4D5E6F"), list.sections.map { it.name })
        // Their places for all lights are told apart the same way.
        assertEquals("Hue Bridge · 1A2B3C", list.place("$hallId/home")?.name)
        // One bridge is never written with its id, whatever it is called.
        assertEquals(mapOf(hallId to "Hue Bridge"), PlaceList.bridgeNames(listOf(hallId to "Hue Bridge")))
    }

    @Test
    fun aPlaceNamedByItselfHasItsBridgeOnlyWhenAnotherBridgeHasAPlaceOfThatName() {
        val list = PlaceList(listOf(hall, garden))

        assertEquals("Kitchen (Bridge in the hall)", list.nameAlone(list.place("$hallId/r1")!!))
        assertEquals("Kitchen (Garden house)", list.nameAlone(list.place("$gardenId/r1")!!))
        assertEquals("Living room", list.nameAlone(list.place("$hallId/r2")!!))
        assertEquals("Shed", list.nameAlone(list.place("$gardenId/r7")!!))

        // In the list itself a place is under its bridge, and has its plain name.
        assertEquals("Kitchen", list.place("$gardenId/r1")?.name)
        // Capitals do not make two names.
        val shouting = PlaceList(listOf(hall, garden.copy(places = listOf(place("r9", "LIVING ROOM")))))
        assertEquals("Living room (Bridge in the hall)", shouting.nameAlone(shouting.place("$hallId/r2")!!))
        // Two places of one bridge that have the same name are not told apart by the bridge.
        val twice = PlaceList(listOf(hall.copy(places = listOf(place("r1", "Den"), place("r2", "Den"))), garden))
        assertEquals("Den", twice.nameAlone(twice.place("$hallId/r1")!!))
    }

    @Test
    fun aBridgeThatCannotBeReachedIsListedWithoutPlaces() {
        val list = PlaceList(listOf(hall.copy(places = emptyList()), garden))

        assertEquals(listOf("Bridge in the hall", "Garden house"), list.sections.map { it.name })
        assertTrue(list.sections[0].places.isEmpty())
        assertEquals(listOf("Garden house", "Kitchen", "Shed"), list.all.map { it.name })
        // The other bridge's kitchen is the only one now.
        assertEquals("Kitchen", list.nameAlone(list.place("$gardenId/r1")!!))
    }

    // endregion

    // region The current place

    @Test
    fun thereIsOneCurrentPlaceAmongThePlacesOfAllBridges() {
        val list = PlaceList(listOf(hall, garden))

        assertEquals("$gardenId/r7", list.current("$gardenId/r7")?.key)
        assertEquals(1, infos(list, current = "$gardenId/r1").count { it.current })
        assertEquals(gardenId, infos(list, current = "$gardenId/r1").single { it.current }.bridgeId)
    }

    @Test
    fun whenTheChosenPlaceIsGoneTheFirstPlaceOfTheFirstBridgeIsCurrent() {
        val list = PlaceList(listOf(hall, garden))

        // A room, not all the lights of the bridge: nobody lights a whole home by pressing Play.
        assertEquals("$hallId/r1", list.first()?.key)
        assertEquals("$hallId/r1", list.current(null)?.key)
        assertEquals("$hallId/r1", list.current("$gardenId/gone")?.key)
        assertEquals("$hallId/r1", list.current("001788fffe000000/r1")?.key)
    }

    @Test
    fun afterTheBridgeOfTheCurrentPlaceIsDisconnectedTheFirstPlaceOfTheFirstBridgeLeftIsCurrent() {
        val chosen = "$hallId/r2"
        assertEquals(chosen, PlaceList(listOf(hall, garden)).current(chosen)?.key)

        val left = PlaceList(listOf(garden))

        assertEquals("$gardenId/r1", left.current(chosen)?.key)
        assertFalse(left.several)
        // With one bridge left it is the whole home again, also for a show that started there before.
        assertEquals("All lights", left.place("$gardenId/home")?.name)
        val startedBefore = PlaceList(listOf(hall, garden)).place("$gardenId/home")!!
        assertEquals("Garden house", startedBefore.name)
        assertEquals("All lights", left.nameAlone(startedBefore))
        assertEquals("Kitchen", left.nameAlone(PlaceList(listOf(hall, garden)).place("$gardenId/r1")!!))
    }

    @Test
    fun aBridgeWithoutPlacesIsPassedOver() {
        val list = PlaceList(listOf(hall.copy(places = emptyList()), garden))

        assertEquals("$gardenId/r1", list.first()?.key)
        // A bridge that has only its place for all lights has that one.
        val bare = PlaceList(listOf(hall.copy(places = listOf(home())), garden))
        assertEquals("$hallId/home", bare.first()?.key)
        assertNull(PlaceList(emptyList()).first())
        assertNull(PlaceList(listOf(hall.copy(places = emptyList()))).current("$hallId/r1"))
    }

    // endregion

    // region Requests from outside

    @Test
    fun aPlaceIsToldWithItsIdItsBridgeAndTheNameItHasByItself() {
        val told = infos(PlaceList(listOf(hall, garden)), current = "$hallId/r2")

        val kitchen = told.first { it.id == "$gardenId/r1" }
        assertEquals("Kitchen", kitchen.name)
        assertEquals("Garden house", kitchen.bridgeName)
        assertEquals("Kitchen (Garden house)", kitchen.nameAlone)
        assertEquals(gardenId, kitchen.bridgeId)
        assertEquals(2, kitchen.lightCount)
        assertEquals("Shed", told.first { it.id == "$gardenId/r7" }.nameAlone)
        assertTrue(told.all { it.bridgeName != null })
    }

    @Test
    fun anIdentifierMeansThatPlaceOnThatBridge() {
        val told = infos(PlaceList(listOf(hall, garden)), current = "$hallId/r2")

        assertEquals("$gardenId/r1", told.named("$gardenId/r1")?.id)
        assertEquals("$hallId/r1", told.named(" $hallId/r1 ")?.id)
        assertEquals(PlaceFound.None, told.find("$gardenId/r2"))
    }

    @Test
    fun anIdentifierFromBeforeMeansThePlaceOnTheBridgePairedThen() {
        val list = PlaceList(listOf(hall, garden))

        // "r1" was kept while the app knew the bridge in the hall only.
        val told = infos(list, current = "$gardenId/r7", former = hallId)
        assertEquals("$hallId/r1", told.named("r1")?.id)
        assertEquals("$hallId/home", told.named("home")?.id)
        // "r7" is a room of the other bridge, which was not there then.
        assertEquals(PlaceFound.None, told.find("r7"))

        // An app that never knew one bridge only has no such identifiers.
        assertEquals(PlaceFound.None, infos(list, current = "$gardenId/r7").find("r1"))
    }

    @Test
    fun aNameThatOneBridgeHasIsThatPlace() {
        val told = infos(PlaceList(listOf(hall, garden)), current = "$hallId/r2")

        assertEquals("$gardenId/r7", told.named("Shed")?.id)
        assertEquals("$gardenId/r7", told.named("  shed ")?.id)
        assertEquals("$hallId/z1", told.named("READING CORNER")?.id)
        // All the lights of a bridge answer to the bridge's name.
        assertEquals("$gardenId/home", told.named("Garden house")?.id)
    }

    @Test
    fun aNameThatSeveralBridgesHaveMeansTheOneOnTheBridgeOfTheCurrentPlace() {
        val list = PlaceList(listOf(hall, garden))

        assertEquals("$hallId/r1", infos(list, current = "$hallId/r2").named("Kitchen")?.id)
        assertEquals("$gardenId/r1", infos(list, current = "$gardenId/r7").named("kitchen")?.id)
        assertEquals("$gardenId/r1", infos(list, current = "$gardenId/r1").named("Kitchen")?.id)
    }

    @Test
    fun aNameThatSeveralBridgesHaveIsRefusedWhenTheCurrentPlacesBridgeHasNone() {
        val attic = BridgePlaces("001788fffe778899", "Attic", listOf(home(), place("r3", "Store")))
        val list = PlaceList(listOf(hall, garden, attic))
        val told = infos(list, current = "001788fffe778899/r3")

        assertEquals(PlaceFound.OnSeveralBridges, told.find("Kitchen"))
        assertNull(told.named("Kitchen"))
        // Written with its bridge, or by its id, it is one place again.
        assertEquals("$gardenId/r1", told.named("Kitchen (Garden house)")?.id)
        assertEquals("$hallId/r1", told.named("$hallId/r1")?.id)
        // And without a current place at all.
        assertEquals(PlaceFound.OnSeveralBridges, infos(list, current = null).find("Kitchen"))
    }

    @Test
    fun aNameNoBridgeHasIsRefusedAndNeverFallsBackToAnotherPlace() {
        val told = infos(PlaceList(listOf(hall, garden)), current = "$hallId/r2")

        assertEquals(PlaceFound.None, told.find("Garage"))
        assertEquals(PlaceFound.None, told.find(""))
        assertEquals(PlaceFound.None, told.find("Kitchen (Attic)"))
        assertNull(told.named("Garage"))
    }

    @Test
    fun withOneBridgeANameIsLookedUpAsBefore() {
        val told = infos(PlaceList(listOf(hall)), current = "$hallId/r2")

        assertEquals("$hallId/r1", told.named("kitchen")?.id)
        assertEquals("$hallId/home", told.named("All lights")?.id)
        assertEquals(PlaceFound.None, told.find("Shed"))
    }

    // endregion
}
