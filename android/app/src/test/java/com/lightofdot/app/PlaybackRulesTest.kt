package com.lightofdot.app

import com.lightofdot.app.assistant.ShowShortcuts
import com.lightofdot.app.playback.PlayRequest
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
    fun theServiceIsDeclaredForTheLightsAndForASound() {
        val manifest = javax.xml.parsers.DocumentBuilderFactory.newInstance().newDocumentBuilder()
            .parse(RepoFiles.androidMain("AndroidManifest.xml"))
        fun attributes(tag: String, attribute: String): List<String> {
            val nodes = manifest.getElementsByTagName(tag)
            return List(nodes.length) { (nodes.item(it) as org.w3c.dom.Element).getAttribute(attribute) }
        }

        // The kinds the service asks for when it starts have to be declared, each with its permission.
        val service = attributes("service", "android:foregroundServiceType").single { it.isNotEmpty() }
        assertEquals(setOf("connectedDevice", "mediaPlayback"), service.split('|').toSet())
        val permissions = attributes("uses-permission", "android:name")
        assertTrue("android.permission.FOREGROUND_SERVICE" in permissions)
        assertTrue("android.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE" in permissions)
        assertTrue("android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK" in permissions)
        // A sound is a file the person picks in the system's own picker: no access to storage is asked for.
        assertTrue(permissions.none { it.contains("STORAGE") || it.contains("READ_MEDIA") })
    }

    @Test
    fun aRequestToPlayIsHandedOutOnce() {
        ShowRemote.requestPlay("aurora", nowMs = 5_000)

        assertEquals(PlayRequest("aurora"), ShowRemote.takePlayRequest(nowMs = 5_400))
        assertNull(ShowRemote.takePlayRequest(nowMs = 5_500))
    }

    @Test
    fun aRequestToPlayCarriesThePlaceItNames() {
        ShowRemote.requestPlay("aurora", nowMs = 5_000, place = "Kitchen")
        assertEquals(PlayRequest("aurora", "Kitchen"), ShowRemote.takePlayRequest(nowMs = 5_100))

        // No place, or an empty one, means the current place.
        ShowRemote.requestPlay("aurora", nowMs = 6_000, place = "  ")
        assertEquals(PlayRequest("aurora", null), ShowRemote.takePlayRequest(nowMs = 6_100))
    }

    @Test
    fun aRequestToPlayThatNobodyCameForIsDropped() {
        ShowRemote.requestPlay("aurora", nowMs = 5_000)
        assertNull(ShowRemote.takePlayRequest(nowMs = 5_000 + ShowRemote.REQUEST_LIVES_MS + 1))
        // And it does not come back.
        assertNull(ShowRemote.takePlayRequest(nowMs = 5_100))

        ShowRemote.requestPlay("lava", nowMs = 9_000)
        assertEquals("lava", ShowRemote.takePlayRequest(nowMs = 9_000 + ShowRemote.REQUEST_LIVES_MS)?.showId)
    }

    @Test
    fun theLatestRequestToPlayReplacesTheOneBefore() {
        ShowRemote.requestPlay("aurora", nowMs = 100, place = "Kitchen")
        ShowRemote.requestPlay("lava", nowMs = 200)

        assertEquals(PlayRequest("lava"), ShowRemote.takePlayRequest(nowMs = 300))
    }
}
