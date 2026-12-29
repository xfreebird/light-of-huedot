package com.lightofdot.app

import com.lightofdot.app.playback.BuiltInSounds
import com.lightofdot.app.playback.CommunitySounds
import com.lightofdot.app.playback.ShowSoundInfo
import com.lightofdot.app.playback.SoundSetting
import com.lightofdot.app.shows.ShowCatalog
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The sounds that come with the app, and silence (spec/show-sound.md, section 5). The files are in the
 * repository's `sounds/builtin` once, for every app, with `sounds.json` as their list.
 */
class BuiltInSoundsTest {

    private val listed = JSONObject(File(RepoFiles.builtInSounds, "sounds.json").readText(Charsets.UTF_8)).getJSONArray("sounds")

    @Test
    fun theAppsListIsTheRepositorys() {
        val theirs = List(listed.length()) { listed.getJSONObject(it).let { item -> item.getString("id") to item.getString("file") } }

        assertEquals(theirs, BuiltInSounds.all.map { it.showId to it.file })
    }

    @Test
    fun everyBuiltInShowButLiveSoundComesWithASound() {
        for (show in ShowCatalog.all) {
            val sound = BuiltInSounds.of(show.id)
            if (show.listens) {
                // It listens, and would hear itself.
                assertNull(show.id, sound)
            } else {
                assertNotNull("${show.id} has no sound", sound)
                assertEquals("${show.id}.mp3", sound!!.file)
            }
        }
        assertEquals(ShowCatalog.all.count { !it.listens }, BuiltInSounds.all.size)
        assertEquals("sound", ShowCatalog.all.single { it.listens }.id)
        // A show of the person's own comes with none.
        assertNull(BuiltInSounds.of("custom-1"))
    }

    @Test
    fun theFilesTheBuildPacksAreTheOnesTheListNames() {
        for (i in 0 until listed.length()) {
            val item = listed.getJSONObject(i)
            val file = File(RepoFiles.builtInSounds, item.getString("file"))
            assertTrue("${file.name} is not there", file.isFile)
            val bytes = file.readBytes()
            assertEquals(file.name, item.getInt("size"), bytes.size)
            assertEquals(file.name, item.getString("sha256"), CommunitySounds.sha256(bytes))
        }
    }

    @Test
    fun theSoundsAreInTheAppFromTheRepositoryAndNotASecondTimeInItsSources() {
        // The build takes sounds/ of the repository as a folder of assets, which is where the player looks.
        val build = File(RepoFiles.root, "android/app/build.gradle.kts").readText()
        assertTrue(build.contains("""assets.srcDir(rootProject.file("../sounds"))"""))
        assertEquals("asset:///builtin/aurora.mp3", BuiltInSounds.of("aurora")!!.uri)
        assertEquals("builtin", RepoFiles.builtInSounds.name)
        assertEquals(File(RepoFiles.root, "sounds"), RepoFiles.builtInSounds.parentFile)
        // That folder holds nothing but the sounds that come with the app, so nothing else gets into the app.
        assertEquals(listOf("builtin"), File(RepoFiles.root, "sounds").list()!!.filter { !it.startsWith(".") })
        val copies = File(RepoFiles.root, "android/app/src").walkTopDown().filter { it.extension == "mp3" || it.extension == "m4a" }.toList()
        assertTrue("$copies", copies.isEmpty())
    }

    // region What a show's sound is, and whether it is heard

    private val cameWithAurora = BuiltInSounds.of("aurora")
    private val mine = ShowSoundInfo("Rain on the roof.m4a", volume = 0.6)

    @Test
    fun aBuiltInShowHasTheSoundItCameWithAtFullVolume() {
        val setting = SoundSetting(cameWithApp = cameWithAurora)

        assertTrue(setting.has)
        assertTrue(setting.heard(playSounds = true))
        assertEquals(1.0, setting.volume, 0.0)
        assertEquals("asset:///builtin/aurora.mp3", setting.uri(ownUri = "file:///own"))
    }

    @Test
    fun aFileOfThePersonsOwnTakesItsPlaceAndGoingBackBringsTheFirstOneBack() {
        val own = SoundSetting(own = mine, cameWithApp = cameWithAurora)
        assertEquals("file:///own", own.uri(ownUri = "file:///own"))
        assertEquals(0.6, own.volume, 0.0)
        assertTrue(own.heard(playSounds = true))

        // Going back deletes the copy: what is left is the sound that came with the app.
        val back = own.copy(own = null)
        assertEquals("asset:///builtin/aurora.mp3", back.uri(ownUri = "file:///own"))
        assertEquals(1.0, back.volume, 0.0)
    }

    @Test
    fun aSoundThatIsSwitchedOffIsNotHeardAndIsStillTheShows() {
        for (setting in listOf(SoundSetting(cameWithApp = cameWithAurora, off = true), SoundSetting(own = mine, cameWithApp = cameWithAurora, off = true))) {
            assertFalse(setting.heard(playSounds = true))
            assertTrue(setting.has)
            // Switched on again, it is as it was.
            assertTrue(setting.copy(off = false).heard(playSounds = true))
            assertEquals(setting.volume, setting.copy(off = false).volume, 0.0)
        }
    }

    @Test
    fun withSoundsOffInSettingsNoShowIsHeardAndEveryShowKeepsItsSound() {
        for (setting in listOf(SoundSetting(cameWithApp = cameWithAurora), SoundSetting(own = mine), SoundSetting(own = mine, cameWithApp = cameWithAurora))) {
            assertFalse(setting.heard(playSounds = false))
            assertTrue(setting.has)
            assertTrue(setting.heard(playSounds = true))
        }
    }

    @Test
    fun aSoundTurnedDownToNothingIsNotPlaying() {
        assertFalse(SoundSetting(own = mine.copy(volume = 0.0)).heard(playSounds = true))
        assertFalse(SoundSetting(cameWithApp = cameWithAurora, cameWithAppVolume = 0.0).heard(playSounds = true))
        assertTrue(SoundSetting(cameWithApp = cameWithAurora, cameWithAppVolume = 0.01).heard(playSounds = true))
        // The person's own file has its own volume: that of the sound it replaced does not count.
        assertTrue(SoundSetting(own = mine, cameWithApp = cameWithAurora, cameWithAppVolume = 0.0).heard(playSounds = true))
    }

    @Test
    fun aShowWithoutASoundIsNeverHeard() {
        val none = SoundSetting()

        assertFalse(none.has)
        assertFalse(none.heard(playSounds = true))
        assertNull(none.uri(ownUri = "file:///own"))
    }

    // endregion
}
