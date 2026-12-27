package com.lightofdot.app

import com.lightofdot.app.assistant.ShowShortcuts
import com.lightofdot.app.playback.ShowRemote
import com.lightofdot.app.playback.showMayRun
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The small rules that decide when a show may run and what the launcher offers. */
class PlaybackRulesTest {

    @Test
    fun onScreenAShowAlwaysRuns() {
        for (notificationShowing in listOf(true, false)) {
            for (listens in listOf(true, false)) {
                assertTrue(showMayRun(onScreen = true, notificationShowing = notificationShowing, listens = listens))
            }
        }
    }

    @Test
    fun offScreenAShowRunsOnlyBehindItsNotification() {
        assertTrue(showMayRun(onScreen = false, notificationShowing = true, listens = false))
        // No notification means no Stop button outside the app, so the show waits.
        assertFalse(showMayRun(onScreen = false, notificationShowing = false, listens = false))
    }

    @Test
    fun aShowThatListensNeverRunsOffScreen() {
        assertFalse(showMayRun(onScreen = false, notificationShowing = true, listens = true))
        assertFalse(showMayRun(onScreen = false, notificationShowing = false, listens = true))
    }

    @Test
    fun theShowJustPlayedComesFirstAmongTheRecentOnes() {
        assertEquals(listOf("aurora"), ShowShortcuts.recentAfter(emptyList(), "aurora"))
        assertEquals(listOf("lava", "aurora"), ShowShortcuts.recentAfter(listOf("aurora"), "lava"))
    }

    @Test
    fun aShowPlayedAgainMovesToTheFrontAndIsNotListedTwice() {
        assertEquals(
            listOf("aurora", "lava", "zen"),
            ShowShortcuts.recentAfter(listOf("lava", "aurora", "zen"), "aurora"),
        )
    }

    @Test
    fun onlyTheThreeMostRecentShowsAreKept() {
        assertEquals(3, ShowShortcuts.RECENT_LIMIT)
        assertEquals(
            listOf("rock", "lava", "aurora"),
            ShowShortcuts.recentAfter(listOf("lava", "aurora", "zen"), "rock"),
        )
        assertEquals(listOf("rock"), ShowShortcuts.recentAfter(listOf("lava", "aurora"), "rock", limit = 1))
    }

    @Test
    fun aRequestToPlayIsHandedOutOnce() {
        ShowRemote.requestPlay("aurora", nowMs = 5_000)

        assertEquals("aurora", ShowRemote.takePlayRequest(nowMs = 5_400))
        assertNull(ShowRemote.takePlayRequest(nowMs = 5_500))
    }

    @Test
    fun aRequestToPlayThatNobodyCameForIsDropped() {
        ShowRemote.requestPlay("aurora", nowMs = 5_000)
        assertNull(ShowRemote.takePlayRequest(nowMs = 5_000 + ShowRemote.REQUEST_LIVES_MS + 1))
        // And it does not come back.
        assertNull(ShowRemote.takePlayRequest(nowMs = 5_100))

        ShowRemote.requestPlay("lava", nowMs = 9_000)
        assertEquals("lava", ShowRemote.takePlayRequest(nowMs = 9_000 + ShowRemote.REQUEST_LIVES_MS))
    }

    @Test
    fun theLatestRequestToPlayReplacesTheOneBefore() {
        ShowRemote.requestPlay("aurora", nowMs = 100)
        ShowRemote.requestPlay("lava", nowMs = 200)

        assertEquals("lava", ShowRemote.takePlayRequest(nowMs = 300))
    }
}
