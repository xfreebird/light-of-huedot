package com.lightofdot.app

import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.ShowCatalog
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/**
 * The texts come from strings/strings.json through generated code. Outside the app there are no resources,
 * so these run on the English texts the generated code carries; they pin down what a slip in the generator
 * would break: plural forms, values filled in, and a literal percent sign.
 */
class StringsTest {
    @Test
    fun pluralFormsFollowTheNumber() {
        assertEquals("1 light", L10n.countLights(1))
        assertEquals("3 lights", L10n.countLights(3))
        assertEquals("6 dots", L10n.countDots(6))
        assertEquals("Your own show. Its one step repeats for as long as it plays.", L10n.customDescription(1))
        assertEquals("Your own show. Its 4 steps repeat for as long as it plays.", L10n.customDescription(4))
    }

    @Test
    fun valuesAreFilledInInOrder() {
        assertEquals("Office · 3 lights", L10n.commonTwoParts("Office", L10n.countLights(3)))
        assertEquals("Step 2 of 5, 4 s", L10n.editorStepOfWithLength(2, 5, "4 s"))
        assertEquals("Waiting for the button… 12 s", L10n.pairWaiting(12))
        assertEquals("1 min 12 s", L10n.durationMinutesSeconds(1, 12))
        assertEquals("Playing in Office · 3 lights", L10n.notificationPlayingInRoom("Office", L10n.countLights(3)))
    }

    @Test
    fun aPercentSignStaysAPercentSign() {
        assertEquals("40 %", L10n.commonPercent(40))
    }

    @Test
    fun everyBuiltInShowHasItsWords() {
        for (show in ShowCatalog.all) {
            assertFalse(show.id, show.name.isBlank())
            assertFalse(show.id, show.tagline.isBlank())
            assertFalse(show.id, show.description.isBlank())
        }
        assertEquals("Aurora", ShowCatalog.all.first().name)
        assertEquals("Live Sound", ShowCatalog.all.last().name)
    }
}
