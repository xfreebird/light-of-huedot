package com.lightofdot.app

import com.lightofdot.app.core.Appearance
import com.lightofdot.app.data.SoundFiles
import com.lightofdot.app.data.KnownBridge
import com.lightofdot.app.data.StartState
import com.lightofdot.app.data.Storage
import com.lightofdot.app.hue.PairedBridge
import com.lightofdot.app.hue.PlaceKey
import com.lightofdot.app.playback.ShowSoundInfo
import com.lightofdot.app.shows.CommunitySound
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.ShowTuning
import com.lightofdot.app.shows.StepColor
import com.lightofdot.app.shows.TimelineStep
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element
import javax.xml.parsers.DocumentBuilderFactory

/**
 * What the device's backup takes and what it leaves, and how the app starts from what a backup brings back:
 * the shows and the settings, and no bridge.
 */
class BackupTest {

    private val bridge = PairedBridge(
        id = "001788fffe1a2b3c",
        host = "192.0.2.10",
        name = "Bridge in the hall",
        fingerprint = "ab:cd:ef:01:23:45",
    )
    private val room = "5f1c2d3e-room"
    private val glow = CustomShow(
        id = "custom-glow",
        name = "Evening glow",
        steps = listOf(
            TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.09, 0.75, 0.9), StepColor(0.95, 0.6, 0.9))),
            TimelineStep(2_000.0, 0.0, listOf(StepColor(0.75, 0.7, 0.8))),
        ),
    )

    /** Uses the app the way a person with a bridge does, so every kind of value is stored. */
    private fun useTheApp(storage: Storage) {
        storage.saveBridges(listOf(bridge))
        storage.currentPlace = PlaceKey.of(bridge.id, room)
        storage.demo = true
        storage.askedToNotify = true
        storage.recentShowIds = listOf("aurora", glow.id)
        storage.saveCustomShows(listOf(glow))
        storage.saveTuning(glow.id, ShowTuning(speed = 1.5, brightness = 0.4))
        storage.saveSound(glow.id, ShowSoundInfo(name = "Rain on the roof.m4a", volume = 0.6))
        storage.appearance = Appearance.DARK
        storage.restoreOnStop = false
        storage.keepAwake = false
        storage.showsGoOn = false
        storage.setCouldNotCarry(bridge.id, true)
        // A built-in show's sound, switched off and turned down, and sounds off on this device.
        storage.setSoundOff("aurora", true)
        storage.saveCameWithAppVolume("lava", 0.3)
        storage.playSounds = false
        storage.saveAwaitedSound(glow.id, CommunitySound("forest-walk.mp3", 412345, "d7ba8b93fc1e157715ff12e62a2c025e8f8e3546eabfe1ec36ee26dc4f09aa0d"))
    }

    // region What is in the file the backup takes

    @Test
    fun theKeptFileHoldsTheShowsAndTheSettingsAndNothingAboutTheBridge() {
        val kept = FakePreferences()
        val device = FakePreferences()
        useTheApp(Storage(kept, device))

        assertEquals(
            setOf(
                "customShows",
                "settings.appearance",
                "settings.restoreOnStop",
                "settings.keepAwake",
                "settings.showsGoOn",
                "tuning.speed.${glow.id}",
                "tuning.brightness.${glow.id}",
                // That the show has a sound, what its file was called and how loud it plays. Not the file.
                "tuning.soundName.${glow.id}",
                "tuning.soundVolume.${glow.id}",
                // What the person did with the sounds two built-in shows came with.
                "tuning.soundOff.aurora",
                "tuning.soundVolume.lava",
            ),
            kept.values.keys,
        )
        val everythingKept = kept.values.entries.joinToString("\n") { "${it.key}=${it.value}" }
        for (secret in listOf(bridge.id, bridge.host, bridge.name, bridge.fingerprint, room)) {
            assertFalse("$secret is in the file the backup takes", everythingKept.contains(secret))
        }
        assertEquals(
            setOf(
                "bridges",
                "bridges.${bridge.id}.host", "bridges.${bridge.id}.name", "bridges.${bridge.id}.fingerprint",
                // That this bridge could not take a show is about the bridge, and stays on the device.
                "bridges.${bridge.id}.couldNotCarry",
                "target.place",
                "demo", "asked.notifications", "recentShows",
                // Whether this device plays sounds at all, and a community show's sound that is still to come.
                "sounds.play",
                "sounds.awaited.${glow.id}",
            ),
            device.values.keys,
        )
    }

    @Test
    fun whatAnEarlierVersionStoredInOneFileIsMovedApart() {
        // Up to now everything was in the device's file.
        val old = FakePreferences()
        useTheApp(Storage(old, old))
        val kept = FakePreferences()
        val device = FakePreferences(old.values)

        val storage = Storage(kept, device)

        assertEquals(listOf(glow), storage.loadCustomShows())
        assertEquals(Appearance.DARK, storage.appearance)
        assertFalse(storage.restoreOnStop)
        assertFalse(storage.keepAwake)
        assertFalse(storage.showsGoOn)
        assertEquals(1.5, storage.loadTuning(glow.id)!!.speed, 1e-6)
        assertEquals(listOf(bridge), storage.loadBridges())
        assertTrue(storage.couldNotCarry(bridge.id))
        assertEquals(PlaceKey.of(bridge.id, room), storage.currentPlace)
        assertTrue(storage.demo)
        assertTrue(storage.askedToNotify)
        assertEquals(listOf("aurora", glow.id), storage.recentShowIds)
        assertTrue(device.values.keys.none { it == "customShows" || it.startsWith("settings.") || it.startsWith("tuning.") })
        assertTrue(kept.values.keys.none { it.startsWith("bridge") || it.startsWith("target.") })

        // Starting again changes nothing, and what the kept file holds is not overwritten by a leftover.
        device.values["customShows"] = "[]"
        assertEquals(listOf(glow), Storage(kept, device).loadCustomShows())
        assertFalse(device.values.containsKey("customShows"))
    }

    // endregion

    // region After a restore

    @Test
    fun afterARestoreTheShowsAndSettingsAreThereAndTheAppAsksForABridge() {
        val before = FakePreferences()
        useTheApp(Storage(before, FakePreferences()))

        // The backup brought back the kept file. The device's file and the bridge key stayed behind.
        val storage = Storage(kept = FakePreferences(before.values), device = FakePreferences())

        assertEquals(listOf(glow), storage.loadCustomShows())
        assertEquals(Appearance.DARK, storage.appearance)
        assertFalse(storage.restoreOnStop)
        assertFalse(storage.keepAwake)
        // Whether shows go on without the app is a setting like the others, and comes along.
        assertFalse(storage.showsGoOn)
        // So does what a built-in show's sound was set to. That sounds were off was the old device's.
        assertTrue(storage.soundOff("aurora"))
        assertEquals(0.3, storage.loadCameWithAppVolume("lava"), 1e-6)
        assertTrue("the new device plays sounds until it is told not to", storage.playSounds)
        assertTrue(storage.loadAwaitedSounds().isEmpty())
        assertFalse(storage.couldNotCarry(bridge.id))
        val tuning = storage.loadTuning(glow.id)!!
        assertEquals(1.5, tuning.speed, 1e-6)
        assertEquals(0.4, tuning.brightness, 1e-6)
        // The show still knows it had a sound, so its screen can say that the file is missing.
        val sound = storage.loadSound(glow.id)!!
        assertEquals("Rain on the roof.m4a", sound.name)
        assertEquals(0.6, sound.volume, 1e-6)

        assertEquals(emptyList<PairedBridge>(), storage.loadBridges())
        assertNull(storage.currentPlace)
        assertFalse(storage.demo)
        assertFalse("the new device asks about notifications itself", storage.askedToNotify)
        assertEquals(emptyList<String>(), storage.recentShowIds)
        assertEquals(StartState.Connect, StartState.from(storage.demo, storage.loadBridges().map { KnownBridge(it, key = null) }))
    }

    @Test
    fun aBridgeIsOnlyUsedWithItsKey() {
        val withKey = KnownBridge(bridge, "key")
        val withoutKey = KnownBridge(bridge.copy(id = "001788fffe4d5e6f"), key = null)

        assertEquals(StartState.Connect, StartState.from(demo = false, bridges = emptyList()))
        // A transfer that copied more than it should: the bridge is remembered, its key cannot be read.
        assertEquals(StartState.Connect, StartState.from(demo = false, bridges = listOf(withoutKey)))
        assertEquals(StartState.Ready(listOf(withKey)), StartState.from(demo = false, bridges = listOf(withKey)))
        // One bridge of several whose key is gone is still listed, so that it can be paired again.
        assertEquals(
            StartState.Ready(listOf(withKey, withoutKey)),
            StartState.from(demo = false, bridges = listOf(withKey, withoutKey)),
        )
        assertEquals(StartState.Demo, StartState.from(demo = true, bridges = emptyList()))
        assertEquals(StartState.Demo, StartState.from(demo = true, bridges = listOf(withKey)))
    }

    // endregion

    // region The sound of a show

    @Test
    fun aShowsSoundIsRememberedWithItsNameAndVolumeAndForgottenWhenRemoved() {
        val storage = Storage(FakePreferences(), FakePreferences())
        assertNull(storage.loadSound("aurora"))

        storage.saveSound("aurora", ShowSoundInfo(name = "Waves.mp3", volume = 0.25))
        storage.saveSound("lava", ShowSoundInfo(name = "Fire.wav"))

        assertEquals(ShowSoundInfo("Waves.mp3", 0.25), storage.loadSound("aurora"))
        assertEquals(1.0, storage.loadSound("lava")!!.volume, 1e-6)

        storage.removeSound("aurora")
        assertNull(storage.loadSound("aurora"))
        assertEquals("Fire.wav", storage.loadSound("lava")!!.name)
    }

    @Test
    fun aVolumeFromABackupIsBroughtBackIntoRange() {
        val kept = FakePreferences()
        val storage = Storage(kept, FakePreferences())
        storage.saveSound("aurora", ShowSoundInfo(name = "Waves.mp3", volume = 0.5))

        kept.values["tuning.soundVolume.aurora"] = 7.5f
        assertEquals(1.0, storage.loadSound("aurora")!!.volume, 1e-6)
        kept.values["tuning.soundVolume.aurora"] = -2f
        assertEquals(0.0, storage.loadSound("aurora")!!.volume, 1e-6)
    }

    @Test
    fun theSoundFilesAreKeptWhereNoBackupLooks() {
        // The rules below name one file of settings to take. The sounds are in a folder of their own, and
        // the app puts that folder in the part of its storage the system never backs up or transfers.
        assertEquals("sounds", SoundFiles.FOLDER)
        val source = RepoFiles.androidMain("java/com/lightofdot/app/data/SoundFiles.kt").readText()
        assertTrue(source.contains("noBackupFilesDir"))
        assertFalse(source.contains("filesDir,") || source.contains("getFilesDir"))
    }

    // endregion

    // region The rules the system reads

    private fun elements(file: String, tag: String): List<Element> {
        val document = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(RepoFiles.androidMain(file))
        val nodes = document.getElementsByTagName(tag)
        return List(nodes.length) { nodes.item(it) as Element }
    }

    private fun assertTakesOnlyTheKeptFile(file: String, section: String) {
        val sections = elements(file, section)
        assertEquals("$file: one <$section>", 1, sections.size)
        val children = sections.single().childNodes
        val rules = List(children.length) { children.item(it) }.filterIsInstance<Element>()
        assertEquals("$file <$section>: one rule", 1, rules.size)
        val rule = rules.single()
        // One file is named to be included, which leaves every other file out.
        assertEquals("$file <$section>", "include", rule.tagName)
        assertEquals("$file <$section>", "sharedpref", rule.getAttribute("domain"))
        assertEquals("$file <$section>", Storage.KEPT_FILE + ".xml", rule.getAttribute("path"))
    }

    @Test
    fun theBackupTakesTheKeptFileAndNothingElse() {
        assertTakesOnlyTheKeptFile("res/xml/data_extraction_rules.xml", "cloud-backup")
        assertTakesOnlyTheKeptFile("res/xml/data_extraction_rules.xml", "device-transfer")
        assertTakesOnlyTheKeptFile("res/xml/backup_rules.xml", "full-backup-content")
        assertTrue(Storage.KEPT_FILE != Storage.DEVICE_FILE)
    }

    @Test
    fun theManifestPointsAtBothSetsOfRules() {
        val application = elements("AndroidManifest.xml", "application").single()
        assertEquals("true", application.getAttribute("android:allowBackup"))
        assertEquals("@xml/data_extraction_rules", application.getAttribute("android:dataExtractionRules"))
        assertEquals("@xml/backup_rules", application.getAttribute("android:fullBackupContent"))
    }

    // endregion
}
