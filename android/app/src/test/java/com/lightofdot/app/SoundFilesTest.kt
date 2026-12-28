package com.lightofdot.app

import com.lightofdot.app.data.SoundFiles
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.io.InputStream

/** The app's own copies of the sounds that shows have (spec/show-sound.md). */
class SoundFilesTest {

    @get:Rule
    val temp = TemporaryFolder()

    private val folder: File get() = File(temp.root, "sounds")
    private fun files() = SoundFiles(folder)
    private fun bytes(size: Int, seed: Int = 1) = ByteArray(size) { ((it * 31 + seed) % 251).toByte() }

    @Test
    fun aPickedFileIsCopiedAndBecomesTheShowsSoundOnlyWhenKept() {
        val files = files()
        val picked = bytes(200_000)

        val incoming = files.copyIn("aurora", picked.inputStream())

        assertNotNull(incoming)
        // Until it is known to play, the show has no sound.
        assertFalse(files.has("aurora"))
        assertTrue(files.keep("aurora", incoming!!))
        assertTrue(files.has("aurora"))
        assertArrayEquals(picked, files.fileFor("aurora").readBytes())
        assertFalse(incoming.exists())
        assertEquals(folder, files.fileFor("aurora").parentFile)
    }

    @Test
    fun aFileLargerThanTheLimitIsRefusedAndNothingIsLeftBehind() {
        val files = files()

        assertNull(files.copyIn("aurora", bytes(1_001).inputStream(), limit = 1_000))

        assertFalse(files.has("aurora"))
        assertTrue(folder.listFiles().orEmpty().isEmpty())
        // Exactly the limit still fits.
        assertNotNull(files.copyIn("aurora", bytes(1_000).inputStream(), limit = 1_000))
    }

    @Test
    fun theLimitIsAHundredMegabytes() {
        assertEquals(100L * 1024 * 1024, SoundFiles.MAX_BYTES)
    }

    @Test
    fun aFileThatIsRefusedLeavesTheSoundTheShowHas() {
        val files = files()
        val first = bytes(5_000, seed = 1)
        files.keep("aurora", files.copyIn("aurora", first.inputStream())!!)

        assertNull(files.copyIn("aurora", bytes(9_000, seed = 2).inputStream(), limit = 6_000))

        assertArrayEquals(first, files.fileFor("aurora").readBytes())
    }

    @Test
    fun aNewSoundTakesThePlaceOfTheOneBefore() {
        val files = files()
        files.keep("aurora", files.copyIn("aurora", bytes(5_000, seed = 1).inputStream())!!)
        val second = bytes(7_000, seed = 2)

        assertTrue(files.keep("aurora", files.copyIn("aurora", second.inputStream())!!))

        assertArrayEquals(second, files.fileFor("aurora").readBytes())
        assertEquals(1, folder.listFiles().orEmpty().size)
    }

    @Test
    fun aCopyThatBreaksOffLeavesNothingBehind() {
        val files = files()
        val breaking = object : InputStream() {
            var read = 0
            override fun read(): Int = if (read++ < 100) 7 else throw IOException("the file went away")
        }

        val failure = runCatching { files.copyIn("aurora", breaking) }.exceptionOrNull()

        assertTrue(failure is IOException)
        assertTrue(folder.listFiles().orEmpty().isEmpty())
    }

    @Test
    fun removingASoundDeletesTheCopyAndOnlyThatOne() {
        val files = files()
        files.keep("aurora", files.copyIn("aurora", bytes(100).inputStream())!!)
        files.keep("lava", files.copyIn("lava", bytes(100).inputStream())!!)
        files.copyIn("aurora", bytes(100).inputStream())

        files.delete("aurora")

        assertFalse(files.has("aurora"))
        assertTrue(files.has("lava"))
        assertEquals(listOf(files.fileFor("lava").name), folder.listFiles().orEmpty().map { it.name })
        // Deleting what is not there is not an error.
        files.delete("aurora")
        files.delete("never-had-one")
    }

    @Test
    fun copiesThatWereOnTheirWayInAreClearedAwayAndSoundsStay() {
        val files = files()
        files.keep("aurora", files.copyIn("aurora", bytes(100).inputStream())!!)
        files.copyIn("lava", bytes(100).inputStream())
        assertEquals(2, folder.listFiles().orEmpty().size)

        files().clearLeftovers()

        assertTrue(files.has("aurora"))
        assertEquals(1, folder.listFiles().orEmpty().size)
        // With no folder yet there is nothing to clear.
        SoundFiles(File(temp.root, "nothing-here")).clearLeftovers()
    }

    @Test
    fun aShowsIdNeverLeadsOutOfTheFolder() {
        val files = files()
        val odd = listOf("../../escape", "a/b", "..", ".", "", "with space", "naïve-ü", "name.incoming", "x".repeat(500), "%2e%2e")

        for (id in odd) {
            val file = files.fileFor(id)
            assertEquals("\"$id\" leaves the folder", folder, file.parentFile)
            assertTrue("\"$id\" became ${file.name}", file.name.all { it.isLetterOrDigit() && it.code < 128 || it in "-_%" })
            assertTrue(file.name.isNotEmpty() && file.name.length <= 120)
            assertFalse("\"$id\" is taken for a copy on its way in", file.name.endsWith(".incoming"))
        }
        // Ids that look alike still get files of their own.
        assertNotEquals(SoundFiles.fileName("a/b"), SoundFiles.fileName("a_b"))
        assertNotEquals(SoundFiles.fileName("a b"), SoundFiles.fileName("a%20b"))
        assertEquals("custom-1b9d6bcd_2", SoundFiles.fileName("custom-1b9d6bcd_2"))
    }
}
