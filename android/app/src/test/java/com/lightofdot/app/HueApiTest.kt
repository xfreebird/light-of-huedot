package com.lightofdot.app

import com.lightofdot.app.hue.HttpResponse
import com.lightofdot.app.hue.HueApi
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueException
import com.lightofdot.app.hue.HueTransport
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class HueApiTest {

    private data class Call(val method: String, val path: String, val body: String?, val headers: Map<String, String>)

    /** Stands in for a bridge: records what was asked and answers from [answer]. */
    private class FakeBridge(private val answer: (Call) -> HttpResponse) : HueTransport {
        val calls = ArrayList<Call>()
        override val host: String = "bridge.test"

        override suspend fun request(
            method: String,
            path: String,
            body: String?,
            headers: Map<String, String>,
            readTimeoutMs: Int,
        ): HttpResponse {
            val call = Call(method, path, body, headers)
            calls += call
            return answer(call)
        }
    }

    private val empty = HttpResponse(200, """{"errors":[],"data":[]}""")

    @Test
    fun readsCarryTheApplicationKey() = runTest {
        val bridge = FakeBridge { empty }
        HueApi(bridge, "secret-key").fetchLights()

        val call = bridge.calls.single()
        assertEquals("GET", call.method)
        assertEquals("/clip/v2/resource/light", call.path)
        assertEquals("secret-key", call.headers["hue-application-key"])
        assertNull(call.body)
    }

    @Test
    fun groupsComeFromRoomsZonesAndHome() = runTest {
        val bridge = FakeBridge { empty }
        HueApi(bridge, "k").fetchGroups(emptyList())
        assertEquals(
            listOf("/clip/v2/resource/room", "/clip/v2/resource/zone", "/clip/v2/resource/bridge_home"),
            bridge.calls.map { it.path },
        )
    }

    @Test
    fun commandsArePutToTheirResource() = runTest {
        val bridge = FakeBridge { empty }
        val command = HueCommand(HueCommand.GROUPED_LIGHT, "g-1", mapOf("on" to mapOf("on" to false)))
        HueApi(bridge, "k").send(command)

        val call = bridge.calls.single()
        assertEquals("PUT", call.method)
        assertEquals("/clip/v2/resource/grouped_light/g-1", call.path)
        assertEquals("""{"on":{"on":false}}""", call.body)
        assertEquals("k", call.headers["hue-application-key"])
    }

    @Test
    fun pairingNeedsNoKeyAndIntroducesTheApp() = runTest {
        val bridge = FakeBridge { HttpResponse(200, """[{"success":{"username":"new-key"}}]""") }
        assertEquals("new-key", HueApi(bridge).createAppKey())

        val call = bridge.calls.single()
        assertEquals("POST", call.method)
        assertEquals("/api", call.path)
        assertEquals("""{"devicetype":"light_of_dot#android"}""", call.body)
        assertTrue(call.headers.isEmpty())
    }

    @Test
    fun pairingReportsTheUnpressedButton() = runTest {
        val bridge = FakeBridge {
            HttpResponse(200, """[{"error":{"type":101,"address":"","description":"link button not pressed"}}]""")
        }
        try {
            HueApi(bridge).createAppKey()
            fail("expected the link button error")
        } catch (e: HueException.LinkButtonNotPressed) {
            // Expected.
        }
    }

    @Test
    fun statusCodesBecomeTheRightErrors() = runTest {
        suspend fun errorFor(status: Int, body: String = ""): HueException = try {
            HueApi(FakeBridge { HttpResponse(status, body) }, "k").fetchLights()
            throw AssertionError("expected an error for $status")
        } catch (e: HueException) {
            e
        }

        assertTrue(errorFor(403) is HueException.Unauthorized)
        assertTrue(errorFor(429) is HueException.RateLimited)
        assertTrue(errorFor(503) is HueException.RateLimited)

        val other = errorFor(404, """{"errors":[{"description":"Not Found"}],"data":[]}""")
        assertTrue(other is HueException.Api)
        assertEquals(404, (other as HueException.Api).status)
        assertEquals("Not Found", other.message)
    }

    @Test
    fun aMissingHomeGroupIsNotFatal() = runTest {
        val bridge = FakeBridge { call ->
            if (call.path.endsWith("bridge_home")) HttpResponse(404, "") else empty
        }
        assertTrue(HueApi(bridge, "k").fetchGroups(emptyList()).isEmpty())
    }
}
