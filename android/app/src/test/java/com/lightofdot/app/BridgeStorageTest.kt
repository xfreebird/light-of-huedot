package com.lightofdot.app

import com.lightofdot.app.data.Storage
import com.lightofdot.app.hue.PairedBridge
import com.lightofdot.app.hue.PlaceKey
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The bridges a device is paired with (spec/bridges.md, section 1): they are a list, in the order they were
 * paired, and the one bridge of an earlier version becomes the first of it, with the place that was chosen,
 * without anybody pairing again. Their keys are in [BridgeKeysTest].
 */
class BridgeStorageTest {

    private val hall = PairedBridge(
        id = "001788fffe1a2b3c",
        host = "192.0.2.10",
        name = "Bridge in the hall",
        fingerprint = "ab:cd:ef:01:23:45",
    )
    private val garden = PairedBridge(
        id = "001788fffe4d5e6f",
        host = "192.0.2.11",
        name = "Garden house",
        fingerprint = "12:34:56:78:9a:bc",
    )
    private val room = "5f1c2d3e-room"

    /** What a version that knew one bridge left in the device's file. */
    private fun anEarlierVersion(place: String? = room) = FakePreferences(
        buildMap {
            put("bridge.id", hall.id)
            put("bridge.host", hall.host)
            put("bridge.name", hall.name)
            put("bridge.fingerprint", hall.fingerprint)
            if (place != null) put("target.group", place)
            put("demo", false)
        },
    )

    @Test
    fun theOneBridgeOfAnEarlierVersionBecomesTheFirstOfTheList() {
        val device = anEarlierVersion()

        val storage = Storage(FakePreferences(), device)

        assertEquals(listOf(hall), storage.loadBridges())
        // The place that was chosen is still chosen: it was kept without a bridge, and is on this one.
        assertEquals(PlaceKey.of(hall.id, room), storage.currentPlace)
        assertEquals(hall.id, storage.formerBridgeId)
        // Nothing is left under the old names.
        assertTrue(device.values.keys.none { it.startsWith("bridge.") || it == "target.group" })
        assertEquals(false, device.values["demo"])
    }

    @Test
    fun startingAgainAfterTheUpdateChangesNothing() {
        val device = anEarlierVersion()
        Storage(FakePreferences(), device)
        val after = HashMap(device.values)

        val storage = Storage(FakePreferences(), device)

        assertEquals(after, device.values)
        assertEquals(listOf(hall), storage.loadBridges())
    }

    @Test
    fun withoutAChosenPlaceNoneIsMadeUp() {
        val storage = Storage(FakePreferences(), anEarlierVersion(place = null))

        assertEquals(listOf(hall), storage.loadBridges())
        assertNull(storage.currentPlace)
    }

    @Test
    fun aListThatIsAlreadyThereIsNotOverwrittenByWhatAnEarlierVersionLeft() {
        val device = FakePreferences()
        val storage = Storage(FakePreferences(), device)
        storage.saveBridges(listOf(garden, hall))
        storage.currentPlace = PlaceKey.of(garden.id, "shed")
        // Left over, for example from an update that was interrupted.
        device.values["bridge.id"] = hall.id
        device.values["bridge.host"] = "192.0.2.99"
        device.values["bridge.fingerprint"] = "00:00"
        device.values["target.group"] = room

        val again = Storage(FakePreferences(), device)

        assertEquals(listOf(garden, hall), again.loadBridges())
        assertEquals(PlaceKey.of(garden.id, "shed"), again.currentPlace)
        assertTrue(device.values.keys.none { it.startsWith("bridge.") || it == "target.group" })
    }

    @Test
    fun aBridgeThatWasNeverPairedToTheEndIsNotListed() {
        // An id without the certificate's fingerprint cannot be connected to.
        val device = FakePreferences(mapOf("bridge.id" to hall.id, "bridge.host" to hall.host))

        val storage = Storage(FakePreferences(), device)

        assertEquals(emptyList<PairedBridge>(), storage.loadBridges())
        assertNull(storage.formerBridgeId)
    }

    @Test
    fun aNewInstallHasNoBridgeFromBefore() {
        val storage = Storage(FakePreferences(), FakePreferences())
        storage.saveBridges(listOf(hall))

        assertNull(storage.formerBridgeId)
    }

    @Test
    fun thatABridgeCouldNotCarryAShowIsKeptWithTheBridgeAndGoesWithIt() {
        val device = FakePreferences()
        val storage = Storage(FakePreferences(), device)
        storage.saveBridges(listOf(hall, garden))
        assertFalse(storage.couldNotCarry(garden.id))

        storage.setCouldNotCarry(garden.id, true)
        assertTrue(Storage(FakePreferences(), device).couldNotCarry(garden.id))
        assertFalse(storage.couldNotCarry(hall.id))

        // The bridge took a show: nothing is kept any more.
        storage.setCouldNotCarry(garden.id, false)
        assertFalse(storage.couldNotCarry(garden.id))
        assertTrue(device.values.keys.none { it.endsWith("couldNotCarry") })

        // A bridge that is disconnected takes it along.
        storage.setCouldNotCarry(garden.id, true)
        storage.saveBridges(listOf(hall))
        assertTrue(device.values.keys.none { it.contains(garden.id) })
        storage.saveBridges(listOf(hall, garden))
        assertFalse(storage.couldNotCarry(garden.id))
    }

    @Test
    fun showsGoOnWithoutTheAppUnlessSwitchedOff() {
        val kept = FakePreferences()
        assertTrue(Storage(kept, FakePreferences()).showsGoOn)

        Storage(kept, FakePreferences()).showsGoOn = false

        assertFalse(Storage(kept, FakePreferences()).showsGoOn)
    }

    @Test
    fun theBridgesAreKeptInTheOrderTheyWerePaired() {
        val device = FakePreferences()
        val storage = Storage(FakePreferences(), device)

        storage.saveBridges(listOf(hall))
        storage.saveBridges(listOf(hall, garden))

        assertEquals(listOf(hall, garden), Storage(FakePreferences(), device).loadBridges())
    }

    @Test
    fun aBridgeThatIsDisconnectedLeavesNothingBehind() {
        val device = FakePreferences()
        val storage = Storage(FakePreferences(), device)
        storage.saveBridges(listOf(hall, garden))

        storage.saveBridges(listOf(garden))

        assertEquals(listOf(garden), storage.loadBridges())
        assertTrue(device.values.entries.none { (key, value) -> key.contains(hall.id) || value.toString().contains(hall.id) })
        // And the last one.
        storage.saveBridges(emptyList())
        assertEquals(emptyList<PairedBridge>(), storage.loadBridges())
        assertTrue(device.values.keys.none { it.contains(garden.id) })
    }

    @Test
    fun aBridgeThatChangedItsAddressOrNameKeepsItsPlaceInTheList() {
        val storage = Storage(FakePreferences(), FakePreferences())
        storage.saveBridges(listOf(hall, garden))

        val moved = hall.copy(host = "192.0.2.77", name = "Hall")
        storage.saveBridges(listOf(moved, garden))

        assertEquals(listOf(moved, garden), storage.loadBridges())
    }

    @Test
    fun nothingAboutABridgeIsInTheFileTheBackupTakes() {
        val kept = FakePreferences()
        val storage = Storage(kept, anEarlierVersion())
        storage.saveBridges(listOf(hall, garden))
        storage.currentPlace = PlaceKey.of(garden.id, "shed")

        assertTrue(kept.values.isEmpty())
    }
}
