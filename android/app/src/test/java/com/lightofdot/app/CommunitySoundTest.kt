package com.lightofdot.app

import com.lightofdot.app.data.SoundFiles
import com.lightofdot.app.data.Storage
import com.lightofdot.app.playback.CommunitySounds
import com.lightofdot.app.playback.SoundFetchException
import com.lightofdot.app.playback.SoundFetchRules
import com.lightofdot.app.playback.SoundFetcher
import com.lightofdot.app.shows.CommunitySound
import com.lightofdot.app.shows.ShareLink
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.net.URL

/**
 * The sound of a community show (spec/community-sound.md): how a link names it, and how the app fetches,
 * checks and keeps it. The links are read against `spec/community-sound-vectors.json`, the same file every
 * app reads. Nothing here asks the website: the fetch is a stand-in.
 */
class CommunitySoundTest {

    @get:Rule
    val folder = TemporaryFolder()

    private val vectors = JSONObject(RepoFiles.communitySoundVectors.readText(Charsets.UTF_8))

    private fun expectedSound(item: JSONObject): CommunitySound? {
        if (item.isNull("sound")) return null
        val sound = item.getJSONObject("sound")
        return CommunitySound(sound.getString("file"), sound.getInt("size"), sound.getString("sum"))
    }

    // region In a link

    @Test
    fun everyLinkOfTheVectorsIsReadAsTheySay() {
        val token = vectors.getString("token")
        val show = vectors.getJSONObject("show")
        val cases = vectors.getJSONArray("read")
        assertTrue(cases.length() > 100)
        var withSound = 0
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val what = "${case.getString("what")} (${case.getString("form")})"
            val text = case.getString("text")

            // A sound never changes which token is found or what show it holds.
            assertEquals("$what: the token", token, ShareLink.tokenIn(text))
            val read = ShareLink.read(text)
            assertNotNull("$what: the show was refused", read)
            assertEquals("$what: the show's name", show.getString("name"), read!!.name)
            val steps = show.getJSONArray("steps")
            assertEquals("$what: steps", steps.length(), read.steps.size)
            for (s in 0 until steps.length()) {
                val step = steps.getJSONObject(s)
                assertEquals("$what: step $s", step.getDouble("durationMs"), read.steps[s].durationMs, TOLERANCE)
                assertEquals("$what: step $s", step.getDouble("fadeMs"), read.steps[s].fadeMs, TOLERANCE)
                val colours = step.getJSONArray("colors")
                assertEquals("$what: step $s", colours.length(), read.steps[s].colors.size)
                for (c in 0 until colours.length()) {
                    val colour = colours.getJSONObject(c)
                    assertEquals("$what: step $s", colour.getDouble("h"), read.steps[s].colors[c].hue, TOLERANCE)
                    assertEquals("$what: step $s", colour.getDouble("s"), read.steps[s].colors[c].saturation, TOLERANCE)
                    assertEquals("$what: step $s", colour.getDouble("b"), read.steps[s].colors[c].brightness, TOLERANCE)
                }
            }

            val expected = expectedSound(case)
            assertEquals("$what: the sound", expected, ShareLink.soundIn(text))
            if (expected != null) withSound += 1
        }
        assertTrue(withSound > 10)
    }

    @Test
    fun whatIsNoLinkHasNoShowAndNoSound() {
        val refused = vectors.getJSONArray("refuse")
        assertTrue(refused.length() > 0)
        for (i in 0 until refused.length()) {
            val case = refused.getJSONObject(i)
            val what = case.getString("what")
            assertNull(what, ShareLink.read(case.getString("text")))
            assertNull(what, ShareLink.soundIn(case.getString("text")))
        }
        assertNull(ShareLink.soundIn(null))
        assertNull(ShareLink.soundIn(""))
    }

    @Test
    fun theLinksTheWebsiteWritesAreReadBack() {
        val made = vectors.getJSONArray("make")
        for (i in 0 until made.length()) {
            val case = made.getJSONObject(i)
            val expected = if (case.isNull("sound")) null else expectedSound(case)
            for (form in listOf("web", "app")) {
                assertEquals("${case.getString("what")} ($form)", expected, ShareLink.soundIn(case.getString(form)))
                assertEquals(case.getString("token"), ShareLink.tokenIn(case.getString(form)))
            }
        }
    }

    @Test
    fun theLimitsAndTheAddressAreTheContracts() {
        val limits = vectors.getJSONObject("limits")
        assertEquals(limits.getInt("nameCharacters"), CommunitySound.MAX_NAME_CHARS)
        assertEquals(limits.getInt("bytes"), CommunitySound.MAX_BYTES)
        assertEquals(vectors.getString("soundsAt"), CommunitySound.SOUNDS_AT)
        assertEquals(vectors.getString("webPrefix"), ShareLink.WEB_PREFIX)
        assertEquals(vectors.getString("appPrefix"), ShareLink.APP_PREFIX)

        // Nothing but the file's name comes from the link.
        val sound = CommunitySound.of("forest-walk.mp3", "412345", SUM)!!
        assertEquals("https://xfreebird.github.io/light-of-huedot/community/sounds/forest-walk.mp3", sound.address)
        assertEquals(412345, sound.size)
    }

    @Test
    fun aNameThatCouldLeadElsewhereIsNeverASound() {
        for (name in listOf("../secret.mp3", "a/b.mp3", "a.mp3?x=1", "a.mp3#x", "A.mp3", "a..mp3", "-a.mp3", "a-.mp3", "a.wav", ".mp3", "a b.mp3", "a%2Fb.mp3")) {
            assertNull(name, CommunitySound.of(name, "10", SUM))
        }
        for (size in listOf("0", "01", "-1", "5242881", "12345678", "1e3", " 10", "")) {
            assertNull(size, CommunitySound.of("a.mp3", size, SUM))
        }
        for (sum in listOf(SUM.uppercase(), SUM.dropLast(1), SUM + "0", "g".repeat(64))) {
            assertNull(sum, CommunitySound.of("a.mp3", "10", sum))
        }
        assertNotNull(CommunitySound.of("a.mp3", "5242880", SUM))
        assertNull(CommunitySound.of(null, "10", SUM))
    }

    // endregion

    // region Fetching

    @Test
    fun onlyTheWebsitesFolderOfSoundsIsAskedOverHttps() {
        assertTrue(SoundFetchRules.mayAsk(CommunitySound.SOUNDS_AT + "forest-walk.mp3"))
        assertFalse(SoundFetchRules.mayAsk("http://xfreebird.github.io/light-of-huedot/community/sounds/forest-walk.mp3"))
        assertFalse(SoundFetchRules.mayAsk("https://example.com/light-of-huedot/community/sounds/forest-walk.mp3"))
        assertFalse(SoundFetchRules.mayAsk(CommunitySound.SOUNDS_AT + "../shows.json"))
        assertFalse(SoundFetchRules.mayAsk(CommunitySound.SOUNDS_AT))
    }

    @Test
    fun aRedirectIsFollowedOnlyToTheSameHostOverHttps() {
        val from = URL(CommunitySound.SOUNDS_AT + "forest-walk.mp3")
        assertTrue(SoundFetchRules.mayFollow(from, URL("https://xfreebird.github.io/elsewhere/forest-walk.mp3")))
        assertTrue(SoundFetchRules.mayFollow(from, URL("https://XFREEBIRD.github.io/elsewhere/forest-walk.mp3")))
        assertFalse(SoundFetchRules.mayFollow(from, URL("http://xfreebird.github.io/light-of-huedot/community/sounds/forest-walk.mp3")))
        assertFalse(SoundFetchRules.mayFollow(from, URL("https://example.com/forest-walk.mp3")))
        assertFalse(SoundFetchRules.mayFollow(from, URL("https://xfreebird.github.io.example.com/forest-walk.mp3")))
        assertFalse(SoundFetchRules.mayFollow(from, URL("https://someone@xfreebird.github.io/forest-walk.mp3")))
        assertFalse(SoundFetchRules.mayFollow(from, URL("https://xfreebird.github.io:8443/forest-walk.mp3")))
        assertTrue(SoundFetchRules.MAX_REDIRECTS <= 3)
    }

    /** The website, standing in: it remembers what it was asked and answers with [answer]. */
    private class FakeWebsite(var answer: (limit: Int) -> ByteArray) : SoundFetcher {
        val asked = ArrayList<Pair<String, Int>>()

        override suspend fun fetch(address: String, limit: Int): ByteArray {
            asked += address to limit
            return answer(limit)
        }
    }

    private val audio = ByteArray(4_000) { ((it * 37 + 11) % 251).toByte() }
    private val theSound = CommunitySound("forest-walk.mp3", audio.size, CommunitySounds.sha256(audio))

    private fun files() = SoundFiles(File(folder.root, "sounds"))

    @Test
    fun aSoundThatArrivesAsTheLinkSaidBecomesTheShowsSound() = runTest {
        val website = FakeWebsite { audio }
        val files = files()
        val tried = ArrayList<File>()
        val sounds = CommunitySounds(website, files) { tried += it; true }

        assertTrue(sounds.fetch("custom-1", theSound))

        // One request, to the one address, with the size the link promised as the most to read.
        assertEquals(listOf(CommunitySound.SOUNDS_AT + "forest-walk.mp3" to audio.size), website.asked)
        assertTrue(files.has("custom-1"))
        assertArrayEquals(audio, files.fileFor("custom-1").readBytes())
        // It was tried out before it was kept, and nothing else is left in the folder.
        assertEquals(1, tried.size)
        assertEquals(listOf(files.fileFor("custom-1").name), File(folder.root, "sounds").list()!!.toList())
    }

    @Test
    fun aFileOfAnotherLengthOrWithAnotherSumIsNotKept() = runTest {
        val files = files()
        var tried = 0
        val shorter = audio.copyOf(audio.size - 1)
        val changed = audio.copyOf().also { it[100] = (it[100] + 1).toByte() }
        for (arrived in listOf(shorter, changed, ByteArray(0), audio + 1)) {
            val sounds = CommunitySounds(FakeWebsite { arrived }, files) { tried += 1; true }
            assertFalse(sounds.fetch("custom-1", theSound))
            assertFalse(files.has("custom-1"))
        }
        // What is not the file is not even tried out, and nothing is left behind.
        assertEquals(0, tried)
        assertTrue(File(folder.root, "sounds").list().isNullOrEmpty())
        assertTrue(CommunitySounds.isTheFile(audio, theSound))
        assertFalse(CommunitySounds.isTheFile(changed, theSound))
    }

    @Test
    fun aFileTheDeviceCannotPlayIsNotKept() = runTest {
        val files = files()
        val sounds = CommunitySounds(FakeWebsite { audio }, files) { false }

        assertFalse(sounds.fetch("custom-1", theSound))

        assertFalse(files.has("custom-1"))
        assertTrue(File(folder.root, "sounds").list().isNullOrEmpty())
    }

    @Test
    fun aFetchThatFailsLeavesTheShowAsItWas() = runTest {
        val files = files()
        // The show has a sound already, as when the person tries again after picking nothing.
        val before = ByteArray(10) { 9 }
        files.keep("custom-1", files.copyIn("custom-1", before.inputStream())!!)
        for (reason in SoundFetchException.Reason.entries) {
            val sounds = CommunitySounds(FakeWebsite { throw SoundFetchException(reason) }, files) { true }
            assertFalse(reason.name, sounds.fetch("custom-1", theSound))
            assertArrayEquals(before, files.fileFor("custom-1").readBytes())
        }
        val wrong = CommunitySounds(FakeWebsite { ByteArray(3) }, files) { true }
        assertFalse(wrong.fetch("custom-1", theSound))
        assertArrayEquals(before, files.fileFor("custom-1").readBytes())
    }

    @Test
    fun tryingAgainAfterAFailureKeepsTheSound() = runTest {
        val files = files()
        val website = FakeWebsite { throw SoundFetchException(SoundFetchException.Reason.UNREACHABLE) }
        val sounds = CommunitySounds(website, files) { true }
        assertFalse(sounds.fetch("custom-1", theSound))

        website.answer = { audio }
        assertTrue(sounds.fetch("custom-1", theSound))

        assertEquals(2, website.asked.size)
        assertArrayEquals(audio, files.fileFor("custom-1").readBytes())
    }

    // endregion

    // region What is remembered about a sound on its way

    @Test
    fun aSoundThatWasAskedForIsRememberedOnTheDeviceUntilItIsThereOrLeft() {
        val kept = FakePreferences()
        val device = FakePreferences()
        val storage = Storage(kept, device)
        assertTrue(storage.loadAwaitedSounds().isEmpty())

        storage.saveAwaitedSound("custom-1", theSound)
        storage.saveAwaitedSound("custom-2", theSound.copy(file = "rain.m4a"))

        // Another start of the app finds both, to offer "Try again" and "Leave it".
        val again = Storage(kept, device).loadAwaitedSounds()
        assertEquals(theSound, again["custom-1"])
        assertEquals("rain.m4a", again["custom-2"]?.file)
        // Not in the file the backup takes: the offer is this device's.
        assertTrue(kept.values.isEmpty())

        storage.removeAwaitedSound("custom-1")
        assertEquals(setOf("custom-2"), Storage(kept, device).loadAwaitedSounds().keys)

        // What is not a sound as a link may name it is not offered.
        device.values["sounds.awaited.custom-3"] = "../x.mp3\n10\n$SUM"
        device.values["sounds.awaited.custom-4"] = "only-two\nparts"
        assertEquals(setOf("custom-2"), Storage(kept, device).loadAwaitedSounds().keys)
    }

    // endregion

    private companion object {
        const val TOLERANCE = 0.0005
        const val SUM = "d7ba8b93fc1e157715ff12e62a2c025e8f8e3546eabfe1ec36ee26dc4f09aa0d"
    }
}
