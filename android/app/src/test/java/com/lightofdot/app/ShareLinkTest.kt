package com.lightofdot.app

import com.lightofdot.app.assistant.ShowLink
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.ShareLink
import com.lightofdot.app.shows.SharedShow
import com.lightofdot.app.shows.StepColor
import com.lightofdot.app.shows.TimelineStep
import com.lightofdot.app.ui.shareText
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.Base64
import java.util.zip.Deflater
import java.util.zip.Inflater

/**
 * Show links, against the vectors every app's tests read: `spec/show-link-vectors.json`, written by
 * `tools/show_link.py`. They are read from their place in the repository, so there is no copy to fall behind.
 */
class ShareLinkTest {

    private val vectors = JSONObject(RepoFiles.showLinkVectors.readText(Charsets.UTF_8))

    private fun each(list: String, check: (what: String, item: JSONObject) -> Unit) {
        val items = vectors.getJSONArray(list)
        assertTrue("$list is empty", items.length() > 0)
        for (i in 0 until items.length()) {
            val item = items.getJSONObject(i)
            check("$list: ${item.getString("what")}", item)
        }
    }

    /** The show a vector expects, as the decoder would give it. */
    private fun expected(show: JSONObject): SharedShow {
        val steps = show.getJSONArray("steps")
        return SharedShow(
            name = show.getString("name"),
            steps = List(steps.length()) { index ->
                val step = steps.getJSONObject(index)
                val colors = step.getJSONArray("colors")
                TimelineStep(
                    durationMs = step.getDouble("durationMs"),
                    fadeMs = step.getDouble("fadeMs"),
                    colors = List(colors.length()) { place ->
                        val color = colors.getJSONObject(place)
                        StepColor(color.getDouble("h"), color.getDouble("s"), color.getDouble("b"))
                    },
                )
            },
        )
    }

    private fun assertSameShow(what: String, expected: SharedShow, actual: SharedShow?) {
        assertNotNull("$what: refused", actual)
        actual!!
        assertEquals("$what: name", expected.name, actual.name)
        assertEquals("$what: number of steps", expected.steps.size, actual.steps.size)
        for ((index, step) in expected.steps.withIndex()) {
            val got = actual.steps[index]
            assertEquals("$what: step $index length", step.durationMs, got.durationMs, TOLERANCE)
            assertEquals("$what: step $index fade", step.fadeMs, got.fadeMs, TOLERANCE)
            assertEquals("$what: step $index number of colours", step.colors.size, got.colors.size)
            for ((place, color) in step.colors.withIndex()) {
                assertEquals("$what: step $index colour $place hue", color.hue, got.colors[place].hue, TOLERANCE)
                assertEquals("$what: step $index colour $place saturation", color.saturation, got.colors[place].saturation, TOLERANCE)
                assertEquals("$what: step $index colour $place brightness", color.brightness, got.colors[place].brightness, TOLERANCE)
            }
        }
    }

    /** A token around any text, for what a decoder must refuse or clean up. */
    private fun tokenAround(text: String): String {
        val squeezer = Deflater(9, true)
        squeezer.setInput(text.toByteArray(Charsets.UTF_8))
        squeezer.finish()
        val packed = ByteArrayOutputStream()
        val buffer = ByteArray(4096)
        while (!squeezer.finished()) packed.write(buffer, 0, squeezer.deflate(buffer))
        squeezer.end()
        return "1" + Base64.getUrlEncoder().withoutPadding().encodeToString(packed.toByteArray())
    }

    /** The JSON inside a token, unpacked without the decoder under test. */
    private fun jsonInside(token: String): String {
        val opener = Inflater(true)
        opener.setInput(Base64.getUrlDecoder().decode(token.substring(1)) + 0.toByte())
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(4096)
        while (!opener.finished()) {
            val count = opener.inflate(buffer)
            if (count == 0) break
            out.write(buffer, 0, count)
        }
        opener.end()
        return out.toString("UTF-8")
    }

    private val evening = CustomShow(
        id = "custom-evening",
        name = "Evening glow",
        steps = listOf(
            TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.083, 0.75, 0.9), StepColor(0.95, 0.6, 0.9), StepColor(0.75, 0.7, 0.9))),
            TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.95, 0.6, 0.85))),
            TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.75, 0.7, 0.8))),
        ),
    )

    // region The shared vectors

    @Test
    fun theVectorsAreForTheFormatThisAppSpeaks() {
        assertEquals(vectors.getString("webPrefix"), ShareLink.WEB_PREFIX)
        assertEquals(vectors.getString("appPrefix"), ShareLink.APP_PREFIX)
        val limits = vectors.getJSONObject("limits")
        assertEquals(limits.getInt("tokenCharacters"), ShareLink.MAX_TOKEN_CHARS)
        assertEquals(limits.getInt("jsonBytes"), ShareLink.MAX_JSON_BYTES)
        assertEquals(limits.getInt("steps"), CustomShow.MAX_STEPS)
        assertEquals(limits.getInt("colours"), CustomShow.MAX_COLORS)
        assertEquals(limits.getInt("nameCharacters"), CustomShow.MAX_NAME_LENGTH)
        assertEquals(limits.getDouble("minMs"), CustomShow.MIN_DURATION_MS, 0.0)
        assertEquals(limits.getDouble("maxMs"), CustomShow.MAX_DURATION_MS, 0.0)
    }

    @Test
    fun aGoodTokenGivesItsShowInAllThreeForms() = each("decode") { what, item ->
        val show = expected(item.getJSONObject("show"))
        assertSameShow("$what, token", show, ShareLink.decode(item.getString("token")))
        assertSameShow("$what, web link", show, ShareLink.read(item.getString("web")))
        assertSameShow("$what, app link", show, ShareLink.read(item.getString("app")))
        assertSameShow("$what, bare token pasted", show, ShareLink.read(item.getString("token")))
    }

    @Test
    fun aMessyTokenIsCleanedUp() = each("clean") { what, item ->
        assertSameShow(what, expected(item.getJSONObject("show")), ShareLink.decode(item.getString("token")))
    }

    @Test
    fun whatMustBeRefusedIsRefused() = each("refuse") { what, item ->
        assertNull(what, ShareLink.read(item.getString("text")))
    }

    @Test
    fun aTokenIsFoundInTheTextAroundIt() = each("find") { what, item ->
        assertEquals(what, item.getString("token"), ShareLink.tokenIn(item.getString("text")))
        assertNotNull(what, ShareLink.read(item.getString("text")))
    }

    // endregion

    // region Writing

    @Test
    fun whatThisAppWritesItReadsBack() = each("decode") { what, item ->
        val show = expected(item.getJSONObject("show"))
        val own = CustomShow("custom-test", show.name, show.steps)
        val token = ShareLink.encode(own)
        assertTrue("$what: ${token.take(12)}", Regex("1[A-Za-z0-9_-]+").matches(token))
        assertSameShow(what, show, ShareLink.decode(token))
        assertEquals(ShareLink.WEB_PREFIX + token, ShareLink.webLink(own))
        assertSameShow("$what, as a link", show, ShareLink.read(ShareLink.webLink(own)))
    }

    @Test
    fun theJsonInsideATokenIsWrittenTheWayTheReferenceWritesIt() = each("decode") { what, item ->
        val show = expected(item.getJSONObject("show"))
        assertEquals(what, jsonInside(item.getString("token")), ShareLink.compactJson(show.name, show.steps))
    }

    @Test
    fun numbersAreShortAndNamesAreQuoted() {
        val step = TimelineStep(1_500.4, 749.6, listOf(StepColor(0.0834, 1.0, 0.0), StepColor(0.5, 0.9996, 0.25)))
        assertEquals(
            """{"n":"a \"b\"\\ \n\u0001é✨","s":[[1500,750,[[0.083,1,0],[0.5,1,0.25]]]]}""",
            ShareLink.compactJson("a \"b\"\\ \n\u0001é✨", listOf(step)),
        )
    }

    @Test
    fun theLargestShowStillMakesAShortLink() {
        val steps = List(CustomShow.MAX_STEPS) { index ->
            TimelineStep(
                durationMs = 300.0 + index * 2_477.0,
                fadeMs = index * 13.0,
                colors = List(CustomShow.MAX_COLORS) { place -> StepColor((index * 7 + place) / 151.0, 1.0 - place / 9.0, 0.3 + place / 11.0) },
            )
        }
        val link = ShareLink.webLink(CustomShow("custom-big", "N".repeat(CustomShow.MAX_NAME_LENGTH), steps))
        assertTrue("${link.length} characters", link.length < 2_000)
        assertEquals(CustomShow.MAX_STEPS, ShareLink.read(link)!!.steps.size)
    }

    @Test
    fun whatGoesOutIsOneLineAndTheLink() {
        val lines = shareText(evening).split("\n")
        assertEquals(2, lines.size)
        assertEquals("“Evening glow”, a light show for Light of Huedot", lines[0])
        assertTrue(lines[1], lines[1].startsWith(ShareLink.WEB_PREFIX))
        assertSameShow("shared", SharedShow(evening.name, evening.steps), ShareLink.read(shareText(evening)))
    }

    @Test
    fun aLinkSaysNothingButTheNameAndTheSteps() {
        val json = JSONObject(jsonInside(ShareLink.encode(evening)))
        assertEquals(setOf("n", "s"), json.keys().asSequence().toSet())
        assertFalse("the id stays at home", jsonInside(ShareLink.encode(evening)).contains("custom-evening"))
    }

    // endregion

    // region A link is a stranger's

    @Test
    fun aTokenThatIsTooLongIsRefused() {
        val long = "1" + "A".repeat(ShareLink.MAX_TOKEN_CHARS)
        assertEquals(ShareLink.MAX_TOKEN_CHARS + 1, long.length)
        assertNull(ShareLink.decode(long))
        assertNull(ShareLink.read(ShareLink.APP_PREFIX + long))
    }

    @Test
    fun aTokenMayComeWithPadding() {
        val token = ShareLink.encode(evening)
        for (padding in listOf("=", "==")) {
            assertSameShow("padded with $padding", SharedShow(evening.name, evening.steps), ShareLink.decode(token + padding))
            assertSameShow("pasted with $padding", SharedShow(evening.name, evening.steps), ShareLink.read(" $token$padding "))
        }
    }

    @Test
    fun onlyJsonIsRead() {
        val good = """{"n":"Ok","s":[[1000,0,[[0.1,1,1]]]]}"""
        assertNotNull(ShareLink.decode(tokenAround(good)))
        assertNotNull(ShareLink.decode(tokenAround(" \n$good\t ")))
        val notJson = listOf(
            """{'n':'Ok','s':[[1000,0,[[0.1,1,1]]]]}""",
            """{n:"Ok",s:[[1000,0,[[0.1,1,1]]]]}""",
            """{"n":"Ok","s":[[1000,0,[[0.1,1,1]]]],}""",
            """{"n":"Ok","s":[[1000,0,[[0.1,1,1]],]]}""",
            """{"n":"Ok", /* note */ "s":[[1000,0,[[0.1,1,1]]]]}""",
            """{"n":"Ok","s":[[1000,0,[[0.1,1,1]]]]} extra""",
            """{"n":"Ok","s":[[1000,0,[[0.1,1,1]]]]}{}""",
            """{"n":"Ok","s":[[01000,0,[[0.1,1,1]]]]}""",
            """{"n":"Ok","s":[[1000,0,[[.1,1,1]]]]}""",
            """{"n":"Ok","s":[[1000,0,[[0.1,1,1]]]],"x":NaN}""",
            """{"n":"O
k","s":[[1000,0,[[0.1,1,1]]]]}""",
            """{"n":"\x41","s":[[1000,0,[[0.1,1,1]]]]}""",
            """{"n":"Ok","s":[[1000,0,[[0.1,1,1]]]]""",
            "",
        )
        for (text in notJson) assertNull(text, ShareLink.decode(tokenAround(text)))
    }

    @Test
    fun valuesOfTheWrongKindAreSkippedNotGuessed() {
        // Text and true are not numbers, also when they look like one.
        assertNull(ShareLink.decode(tokenAround("""{"s":[["1000",0,[[0.1,1,1]]]]}""")))
        assertNull(ShareLink.decode(tokenAround("""{"s":[[true,0,[[0.1,1,1]]]]}""")))
        assertNull(ShareLink.decode(tokenAround("""{"s":[[1000,0,[["0.1",1,1]]]]}""")))
        assertNull(ShareLink.decode(tokenAround("""{"s":[[1000,0,[[0.1,1,null]]]]}""")))
        assertNull(ShareLink.decode(tokenAround("""{"s":{"0":[1000,0,[[0.1,1,1]]]}}""")))
        // A number too large to be one is not finite, and the step it is in is left out.
        val show = ShareLink.decode(tokenAround("""{"n":7,"s":[[1e999,0,[[0.1,1,1]]],[2000,1e999,[[0.1,1,1]]],[3000,0,[[0.2,1,1]]]]}"""))
        assertEquals("", show!!.name)
        assertEquals(listOf(3_000.0), show.steps.map { it.durationMs })
        // Escapes in a name are read as JSON reads them.
        assertEquals("a\"b\\c/dé\u00e9", ShareLink.decode(tokenAround("""{"n":"a\"b\\c\/d\u00e9é","s":[[1000,0,[[0.1,1,1]]]]}"""))!!.name)
    }

    @Test
    fun bracketsWithoutEndDoNoHarm() {
        // Tens of thousands of nested lists squeeze into a short token. It is refused, not followed down.
        for (text in listOf("[".repeat(60_000), "{\"s\":" + "[".repeat(60_000), "{\"a\":".repeat(10_000))) {
            val token = tokenAround(text)
            assertTrue("${token.length} characters", token.length < ShareLink.MAX_TOKEN_CHARS)
            assertNull(ShareLink.decode(token))
        }
        // A little nesting in a part the app does not read is fine.
        assertNotNull(ShareLink.decode(tokenAround("""{"later":[[[[[[1]]]]]],"s":[[1000,0,[[0.1,1,1]]]]}""")))
    }

    @Test
    fun whatUnpacksToTooMuchIsRefusedAtTheLimit() {
        fun padded(bytes: Int): String {
            val start = """{"s":[[1000,0,[[0.1,1,1]]]],"pad":""""
            return start + "a".repeat(bytes - start.length - 2) + "\"}"
        }
        assertEquals(ShareLink.MAX_JSON_BYTES, padded(ShareLink.MAX_JSON_BYTES).length)
        assertNotNull(ShareLink.decode(tokenAround(padded(ShareLink.MAX_JSON_BYTES))))
        assertNull(ShareLink.decode(tokenAround(padded(ShareLink.MAX_JSON_BYTES + 1))))
        // Megabytes of zeros in a token of legal length: stopped at the limit, not unpacked.
        assertNull(ShareLink.decode(tokenAround("0".repeat(8_000_000))))
    }

    @Test
    fun bytesThatAreNotTextAreRefused() {
        val squeezer = Deflater(9, true)
        squeezer.setInput(byteArrayOf('{'.code.toByte(), 0xC3.toByte(), 0x28, '}'.code.toByte()))
        squeezer.finish()
        val buffer = ByteArray(64)
        val count = squeezer.deflate(buffer)
        squeezer.end()
        assertNull(ShareLink.decode("1" + Base64.getUrlEncoder().withoutPadding().encodeToString(buffer.copyOf(count))))
    }

    @Test
    fun aLongNameIsCutBetweenCharactersNotThroughOne() {
        val name = "🌈".repeat(40)
        val read = ShareLink.decode(tokenAround("""{"n":"$name","s":[[1000,0,[[0.1,1,1]]]]}"""))!!
        assertEquals("thirty characters, as the spec counts them", "🌈".repeat(30), read.name)
        val kept = read.toCustomShow("custom-x", "My show")
        assertTrue(kept.name.length <= CustomShow.MAX_NAME_LENGTH)
        assertEquals("no half of an emoji is left over", "🌈".repeat(15), kept.name)
        assertEquals("🌈".repeat(15), CustomShow.cutName("🌈".repeat(15) + "x"))
        assertEquals("x" + "🌈".repeat(14), CustomShow.cutName("x" + "🌈".repeat(20)))
    }

    // endregion

    // region What the app does with a show that arrived

    @Test
    fun aShowThatArrivedBecomesOneOfTheUsersOwn() {
        val arrived = ShareLink.read(ShareLink.webLink(evening))!!
        val kept = arrived.toCustomShow("custom-new", "My show")
        assertEquals("custom-new", kept.id)
        assertEquals("Evening glow", kept.name)
        assertEquals(kept, kept.sanitized())
        assertEquals(3, kept.steps.size)

        val nameless = ShareLink.decode(tokenAround("""{"s":[[1000,0,[[0.3,1,1]]]]}"""))!!
        assertEquals("My show", nameless.toCustomShow("custom-n", "My show").name)
    }

    @Test
    fun aShowTheUserAlreadyHasIsRecognised() {
        // As the editor keeps it: finer numbers than a link carries.
        val mine = evening.copy(
            steps = evening.steps.map { step -> step.copy(colors = step.colors.map { it.copy(hue = it.hue + 0.0003) }) },
        )
        val arrived = ShareLink.read(ShareLink.webLink(mine))!!.toCustomShow("custom-incoming", "My show")
        assertTrue(ShareLink.same(mine, arrived))
        assertTrue(ShareLink.same(arrived, mine))
        assertFalse("another name", ShareLink.same(mine, arrived.copy(name = "Evening glow 2")))
        assertFalse("another colour", ShareLink.same(mine, arrived.withStep(0, arrived.steps[0].copy(colors = listOf(StepColor(0.5, 1.0, 1.0))))))
        assertFalse("another length", ShareLink.same(mine, arrived.withStep(1, arrived.steps[1].copy(durationMs = 5_000.0))))
        assertFalse("one step fewer", ShareLink.same(mine, arrived.removingStep(2)))
    }

    @Test
    fun aLinkThatCarriesAShowIsNotALinkToAShowsScreen() {
        val link = ShareLink.APP_PREFIX + ShareLink.encode(evening)
        assertTrue(ShowLink.carriesShow(link))
        assertNull("it names no show to open", ShowLink.showId(link))
        assertFalse(ShowLink.carriesShow("lightofhuedot://show/aurora"))
        assertFalse(ShowLink.carriesShow("https://import/abc"))
        assertFalse(ShowLink.carriesShow("lightofhuedot://imports/abc"))
        assertFalse(ShowLink.carriesShow(null))
        assertFalse(ShowLink.carriesShow(""))
    }

    // endregion

    private companion object {
        /** What the vectors ask for. */
        const val TOLERANCE = 0.0005
    }
}
