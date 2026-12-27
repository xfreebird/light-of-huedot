package com.lightofdot.app

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.core.Rgb
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.CustomShowJson
import com.lightofdot.app.shows.PatternKind
import com.lightofdot.app.shows.StepColor
import com.lightofdot.app.shows.TimelineStep
import com.lightofdot.app.shows.formatDuration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class CustomShowTest {

    private val amber = StepColor(0.09, 0.75, 0.9)
    private val rose = StepColor(0.95, 0.6, 0.8)
    private val violet = StepColor(0.74, 0.7, 0.7)

    private fun step(durationMs: Double = 4_000.0, fadeMs: Double = 2_000.0, vararg colors: StepColor = arrayOf(amber)) =
        TimelineStep(durationMs, fadeMs, colors.toList())

    private fun close(expected: Rgb, actual: Rgb) {
        assertEquals(expected.r, actual.r, 1e-9)
        assertEquals(expected.g, actual.g, 1e-9)
        assertEquals(expected.b, actual.b, 1e-9)
    }

    // region hsv

    @Test
    fun hsvGivesTheFamiliarColours() {
        close(Rgb(1.0, 0.0, 0.0), DotColor.hsv(0.0, 1.0, 1.0))
        close(Rgb(1.0, 1.0, 0.0), DotColor.hsv(1.0 / 6.0, 1.0, 1.0))
        close(Rgb(0.0, 1.0, 0.0), DotColor.hsv(1.0 / 3.0, 1.0, 1.0))
        close(Rgb(0.0, 1.0, 1.0), DotColor.hsv(0.5, 1.0, 1.0))
        close(Rgb(0.0, 0.0, 1.0), DotColor.hsv(2.0 / 3.0, 1.0, 1.0))
        close(Rgb(1.0, 0.0, 1.0), DotColor.hsv(5.0 / 6.0, 1.0, 1.0))
        close(Rgb(1.0, 1.0, 1.0), DotColor.hsv(0.3, 0.0, 1.0))
        close(Rgb(0.0, 0.0, 0.0), DotColor.hsv(0.3, 1.0, 0.0))
        close(Rgb(1.0, 0.5, 0.5), DotColor.hsv(0.0, 0.5, 1.0))
        close(Rgb(0.5, 0.25, 0.0), DotColor.hsv(1.0 / 12.0, 1.0, 0.5))
    }

    @Test
    fun hsvWrapsTheHueAndClampsTheRest() {
        close(DotColor.hsv(0.0, 1.0, 1.0), DotColor.hsv(1.0, 1.0, 1.0))
        close(DotColor.hsv(0.25, 1.0, 1.0), DotColor.hsv(1.25, 1.0, 1.0))
        close(DotColor.hsv(0.75, 1.0, 1.0), DotColor.hsv(-0.25, 1.0, 1.0))
        close(DotColor.hsv(0.4, 1.0, 1.0), DotColor.hsv(0.4, 3.0, 2.0))
    }

    @Test
    fun aStepColourKeepsItsBrightnessOutOfTheColour() {
        val dim = StepColor(0.5, 1.0, 0.2)
        close(Rgb(0.0, 1.0, 1.0), dim.rgb)
        assertTrue(dim.isLit)
        assertFalse(StepColor(0.5, 1.0, 0.0).isLit)
    }

    // endregion

    // region formatDuration

    @Test
    fun durationsReadNaturally() {
        assertEquals("4 s", formatDuration(4_000.0))
        assertEquals("0.3 s", formatDuration(300.0))
        assertEquals("0.5 s", formatDuration(500.0))
        assertEquals("0.75 s", formatDuration(750.0))
        assertEquals("1 s", formatDuration(1_000.0))
        assertEquals("1.5 s", formatDuration(1_500.0))
        assertEquals("12 s", formatDuration(12_000.0))
        assertEquals("45 s", formatDuration(45_000.0))
        assertEquals("0 s", formatDuration(0.0))
    }

    @Test
    fun fromAMinuteUpDurationsUseMinutes() {
        assertEquals("1 min", formatDuration(60_000.0))
        assertEquals("1 min 12 s", formatDuration(72_000.0))
        assertEquals("1 min 13 s", formatDuration(72_500.0))
        assertEquals("24 min", formatDuration(1_440_000.0))
    }

    // endregion

    // region sanitized

    @Test
    fun aSoundShowIsLeftAsItIs() {
        val show = CustomShow("custom-a", "Evening", listOf(step(), step(2_000.0, 0.0, rose, violet)))
        assertEquals(show, show.sanitized())
    }

    @Test
    fun theNameIsTrimmedCutAndNeverBlank() {
        assertEquals("Evening", CustomShow("custom-a", "  Evening \n", listOf(step())).sanitized().name)
        assertEquals("My show", CustomShow("custom-a", "   ", listOf(step())).sanitized().name)
        val long = CustomShow("custom-a", "x".repeat(50), listOf(step())).sanitized().name
        assertEquals(30, long.length)
    }

    @Test
    fun aShowAlwaysHasBetweenOneAndTwentyFourSteps() {
        val empty = CustomShow("custom-a", "A", emptyList()).sanitized()
        assertEquals(CustomShow.starterSteps(), empty.steps)

        val many = CustomShow("custom-a", "A", List(40) { step(1_000.0 + it) }).sanitized()
        assertEquals(24, many.steps.size)
        assertEquals(1_000.0, many.steps.first().durationMs, 0.0)
        assertEquals(1_023.0, many.steps.last().durationMs, 0.0)
    }

    @Test
    fun timesAndColoursAreBroughtInsideTheirLimits() {
        val wild = CustomShow(
            "custom-a",
            "A",
            listOf(
                TimelineStep(10.0, 5_000.0, listOf(StepColor(1.4, -0.2, 7.0))),
                TimelineStep(900_000.0, -3.0, emptyList()),
                TimelineStep(2_000.0, 9_000.0, List(9) { amber }),
                TimelineStep(Double.NaN, Double.NaN, listOf(StepColor(Double.NaN, 0.5, 0.5))),
            ),
        ).sanitized()

        assertEquals(TimelineStep(300.0, 300.0, listOf(StepColor(1.0, 0.0, 1.0))), wild.steps[0])
        assertEquals(TimelineStep(60_000.0, 0.0, listOf(StepColor(0.0, 0.0, 0.8))), wild.steps[1])
        assertEquals(2_000.0, wild.steps[2].fadeMs, 0.0)
        assertEquals(6, wild.steps[2].colors.size)
        assertEquals(TimelineStep(300.0, 0.0, listOf(StepColor(0.0, 0.5, 0.5))), wild.steps[3])
    }

    @Test
    fun aNewShowStartsWithThreeGentleSteps() {
        val steps = CustomShow.starterSteps()
        assertEquals(
            listOf(
                TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.09, 0.75, 0.9))),
                TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.95, 0.6, 0.8))),
                TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.74, 0.7, 0.7))),
            ),
            steps,
        )
    }

    // endregion

    // region toConfig

    @Test
    fun theShowBecomesAConfigTheEngineCanPlay() {
        val show = CustomShow("custom-a", "Evening", CustomShow.starterSteps())
        val config = show.toConfig()
        assertEquals("custom-a", config.id)
        assertEquals("Evening", config.name)
        assertEquals("3 steps · 12 s loop", config.tagline)
        assertEquals("Your own show. Its 3 steps repeat for as long as it plays.", config.description)
        assertEquals(PatternKind.TIMELINE, config.pattern)
        assertEquals(show.steps, config.timeline)
        assertEquals(listOf(amber.rgb, rose.rgb, violet.rgb), config.palette)
        assertEquals(amber.rgb, config.base)
        assertTrue(config.isCustom)
        assertFalse(config.intense)
    }

    @Test
    fun aShowWithOneStepSaysSo() {
        val config = CustomShow("custom-a", "One", listOf(step(4_000.0, 0.0))).toConfig()
        assertEquals("1 step · 4 s loop", config.tagline)
        assertEquals("Your own show. Its one step repeats for as long as it plays.", config.description)
        assertFalse("a single step never flashes", config.intense)
    }

    @Test
    fun theTaglineAddsUpTheLoop() {
        val config = CustomShow("custom-a", "Long", listOf(step(45_000.0), step(27_000.0), step(300.0))).toConfig()
        assertEquals("3 steps · 1 min 12 s loop", config.tagline)
    }

    @Test
    fun thePaletteIsTheLitColoursInOrderWithoutRepeatsAndAtMostSix() {
        val off = StepColor(0.3, 1.0, 0.0)
        val dimAmber = amber.copy(brightness = 0.2)
        val mixed = CustomShow(
            "custom-a",
            "Mixed",
            listOf(step(4_000.0, 0.0, off, rose), step(4_000.0, 0.0, amber, rose, dimAmber)),
        ).toConfig()
        assertEquals(listOf(rose.rgb, amber.rgb), mixed.palette)

        val many = CustomShow(
            "custom-a",
            "Many",
            listOf(step(4_000.0, 0.0, *Array(6) { StepColor(it / 10.0, 1.0, 1.0) }), step(4_000.0, 0.0, violet, rose)),
        ).toConfig()
        assertEquals(6, many.palette.size)
        assertEquals(DotColor.hsv(0.5, 1.0, 1.0), many.palette.last())

        val dark = CustomShow("custom-a", "Dark", listOf(step(4_000.0, 0.0, off))).toConfig()
        assertEquals(listOf(Rgb.White), dark.palette)
        assertEquals(Rgb.White, dark.base)
    }

    @Test
    fun onlyQuickJumpsCountAsFlashes() {
        fun intense(vararg steps: TimelineStep) = CustomShow("custom-a", "A", steps.toList()).toConfig().intense

        assertTrue(intense(step(500.0, 0.0), step(500.0, 0.0, rose)))
        assertTrue(intense(step(4_000.0, 2_000.0), step(999.0, 149.0, rose)))
        assertFalse("a jump that is held for a second", intense(step(1_000.0, 0.0), step(1_000.0, 0.0, rose)))
        assertFalse("a quick step that glides", intense(step(500.0, 150.0), step(500.0, 150.0, rose)))
        assertFalse("one step alone", intense(step(500.0, 0.0)))
    }

    @Test
    fun builtInShowsAreNotCustom() {
        assertFalse(com.lightofdot.app.shows.ShowCatalog.all.any { it.isCustom })
    }

    // endregion

    // region editing

    @Test
    fun stepsCanBeChangedCopiedMovedAndRemoved() {
        val a = step(1_000.0)
        val b = step(2_000.0)
        val c = step(3_000.0)
        val show = CustomShow("custom-a", "A", listOf(a, b, c))

        assertEquals(listOf(a, c, c), show.withStep(1, c).steps)
        assertEquals(listOf(a, b, b, c), show.duplicatingStep(1).steps)
        assertEquals(listOf(a, b, c, a), show.appendingCopyOfStep(0).steps)
        assertEquals(listOf(b, a, c), show.movingStep(1, -1).steps)
        assertEquals(listOf(a, c, b), show.movingStep(1, 1).steps)
        assertEquals(listOf(a, c), show.removingStep(1).steps)
    }

    @Test
    fun editsThatCannotBeDoneLeaveTheShowAlone() {
        val show = CustomShow("custom-a", "A", listOf(step(1_000.0), step(2_000.0)))
        assertSame(show, show.withStep(5, step()))
        assertSame(show, show.movingStep(0, -1))
        assertSame(show, show.movingStep(1, 1))
        assertSame(show, show.removingStep(9))

        val single = CustomShow("custom-a", "A", listOf(step()))
        assertSame(single, single.removingStep(0))

        val full = CustomShow("custom-a", "A", List(24) { step() })
        assertSame(full, full.duplicatingStep(3))
        assertSame(full, full.appendingCopyOfStep(3))
        assertSame(show, show.appendingCopyOfStep(2))
    }

    @Test
    fun aStepKnowsHowLongTheBridgeNeedsForIt() {
        val one = step(300.0, 0.0, amber)
        val two = step(300.0, 0.0, amber, rose)
        assertEquals(1_000.0, one.neededMs(count = 6, groupAvailable = true), 0.0)
        assertEquals(750.0, one.neededMs(count = 6, groupAvailable = false), 0.0)
        assertEquals(125.0, one.neededMs(count = 1, groupAvailable = true), 0.0)
        assertEquals(750.0, two.neededMs(count = 6, groupAvailable = true), 0.0)
    }

    // endregion

    // region JSON

    @Test
    fun showsSurviveBeingWrittenAndReadBack() {
        val shows = listOf(
            CustomShow("custom-a", "Evening \"glow\"", CustomShow.starterSteps()),
            CustomShow("custom-b", "Chase", listOf(step(750.0, 0.0, amber, rose, violet), step(300.0, 150.0, rose))),
        )
        assertEquals(shows, CustomShowJson.decode(CustomShowJson.encode(shows)))
        assertEquals(emptyList<CustomShow>(), CustomShowJson.decode(CustomShowJson.encode(emptyList())))
    }

    @Test
    fun theWrittenFormIsTheAgreedOne() {
        val text = CustomShowJson.encode(listOf(CustomShow("custom-a", "A", listOf(step(4_000.0, 2_000.0, StepColor(0.5, 1.0, 0.25))))))
        assertEquals(
            """[{"id":"custom-a","name":"A","steps":[{"durationMs":4000.0,"fadeMs":2000.0,"colors":[{"h":0.5,"s":1.0,"b":0.25}]}]}]""",
            text,
        )
    }

    @Test
    fun readingForgivesWhatItCannotUse() {
        assertEquals(emptyList<CustomShow>(), CustomShowJson.decode(null))
        assertEquals(emptyList<CustomShow>(), CustomShowJson.decode(""))
        assertEquals(emptyList<CustomShow>(), CustomShowJson.decode("not json"))
        assertEquals(emptyList<CustomShow>(), CustomShowJson.decode("""{"id":"custom-a"}"""))

        val text = """
            [
              7,
              {"name":"No id"},
              {"id":"aurora","name":"Not one of ours","steps":[]},
              {"id":"custom-a","name":"  Kept  ","steps":[
                "nope",
                {"fadeMs":100},
                {"durationMs":100,"fadeMs":5000,"colors":[{"h":0.5,"s":2,"b":0.5},{"h":0.1},"x"]}
              ]},
              {"id":"custom-a","name":"Same id again","steps":[]},
              {"id":"custom-b","steps":[]}
            ]
        """.trimIndent()
        val shows = CustomShowJson.decode(text)
        assertEquals(listOf("custom-a", "custom-b"), shows.map { it.id })

        val kept = shows[0]
        assertEquals("Kept", kept.name)
        assertEquals(listOf(TimelineStep(300.0, 300.0, listOf(StepColor(0.5, 1.0, 0.5)))), kept.steps)

        val bare = shows[1]
        assertEquals("My show", bare.name)
        assertEquals(CustomShow.starterSteps(), bare.steps)
    }

    // endregion
}
