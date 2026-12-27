package com.lightofdot.app

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueException
import com.lightofdot.app.hue.HueJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class HueJsonTest {

    private val lightsJson = """
        {"errors":[],"data":[
          {"id":"l-colour","owner":{"rid":"d1","rtype":"device"},"metadata":{"name":"Sofa"},
           "on":{"on":true},"dimming":{"brightness":80.5},
           "color_temperature":{"mirek":null,"mirek_valid":false,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":500}},
           "color":{"xy":{"x":0.4,"y":0.3}}},
          {"id":"l-white","owner":{"rid":"d2","rtype":"device"},"metadata":{"name":"desk"},
           "on":{"on":false},"dimming":{"brightness":0.0},
           "color_temperature":{"mirek":366,"mirek_valid":true,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":454}}},
          {"id":"l-dim","owner":{"rid":"d3","rtype":"device"},"metadata":{"name":"Attic"},
           "on":{"on":true},"dimming":{"brightness":40.0}},
          {"id":"l-plug","owner":{"rid":"d4","rtype":"device"},"metadata":{"name":"Plug"},
           "on":{"on":true}}
        ]}
    """.trimIndent()

    private val roomsJson = """
        {"errors":[],"data":[
          {"id":"r1","metadata":{"name":"living room"},
           "children":[{"rid":"d1","rtype":"device"},{"rid":"d2","rtype":"device"}],
           "services":[{"rid":"g-r1","rtype":"grouped_light"}]},
          {"id":"r2","metadata":{"name":"Attic"},
           "children":[{"rid":"d3","rtype":"device"}],
           "services":[{"rid":"g-r2","rtype":"grouped_light"}]},
          {"id":"r3","metadata":{"name":"Garage"},
           "children":[{"rid":"d4","rtype":"device"}],
           "services":[{"rid":"g-r3","rtype":"grouped_light"}]}
        ]}
    """.trimIndent()

    private val zonesJson = """
        {"errors":[],"data":[
          {"id":"z1","metadata":{"name":"Downstairs"},
           "children":[{"rid":"l-colour","rtype":"light"},{"rid":"l-plug","rtype":"light"}],
           "services":[{"rid":"g-z1","rtype":"grouped_light"}]}
        ]}
    """.trimIndent()

    private val homeJson = """
        {"errors":[],"data":[{"id":"h","children":[],"services":[
          {"rid":"x","rtype":"entertainment"},{"rid":"g-home","rtype":"grouped_light"}]}]}
    """.trimIndent()

    @Test
    fun lightsAreReadWithWhatTheyCanDo() {
        val lights = HueJson.parseLights(lightsJson).associateBy { it.id }
        assertEquals(setOf("l-colour", "l-white", "l-dim", "l-plug"), lights.keys)

        val colour = lights.getValue("l-colour")
        assertEquals("Sofa", colour.name)
        assertEquals("d1", colour.deviceId)
        assertTrue(colour.supportsDimming && colour.supportsColor && colour.supportsColorTemperature)
        assertTrue(colour.isOn)
        assertEquals(80.5, colour.brightness, 0.0)
        assertEquals(0.4, colour.x!!, 0.0)
        assertEquals(0.3, colour.y!!, 0.0)
        assertNull(colour.mirek)

        val white = lights.getValue("l-white")
        assertFalse(white.supportsColor)
        assertTrue(white.supportsColorTemperature)
        assertFalse(white.isOn)
        assertEquals(366, white.mirek)
        assertEquals(153, white.mirekMin)
        assertEquals(454, white.mirekMax)
        assertNull(white.x)

        val dim = lights.getValue("l-dim")
        assertTrue(dim.supportsDimming)
        assertFalse(dim.supportsColor || dim.supportsColorTemperature)
        assertEquals(153, dim.mirekMin)
        assertEquals(500, dim.mirekMax)

        assertFalse(lights.getValue("l-plug").supportsDimming)
    }

    @Test
    fun groupsAreHomeThenRoomsThenZonesAndNeverContainPlugs() {
        val lights = HueJson.parseLights(lightsJson)
        val groups = HueJson.buildGroups(lights, roomsJson, zonesJson, homeJson)

        assertEquals(listOf("home", "r2", "r1", "z1"), groups.map { it.id })
        assertEquals(listOf(GroupKind.HOME, GroupKind.ROOM, GroupKind.ROOM, GroupKind.ZONE), groups.map { it.kind })

        val home = groups[0]
        assertEquals("All lights", home.name)
        // A–Z without regard to case: Attic, desk, Sofa.
        assertEquals(listOf("l-dim", "l-white", "l-colour"), home.lightIds)
        assertEquals("g-home", home.groupedLightId)

        val living = groups[2]
        assertEquals("living room", living.name)
        assertEquals(listOf("l-white", "l-colour"), living.lightIds)
        assertEquals("g-r1", living.groupedLightId)

        assertEquals(listOf("l-dim"), groups[1].lightIds)
        assertEquals(listOf("l-colour"), groups[3].lightIds)
        assertEquals("g-z1", groups[3].groupedLightId)
    }

    @Test
    fun allLightsStillWorksWithoutAHomeGroup() {
        val groups = HueJson.buildGroups(HueJson.parseLights(lightsJson), roomsJson, zonesJson, null)
        assertEquals("home", groups.first().id)
        assertNull(groups.first().groupedLightId)
    }

    @Test
    fun aBridgeWithoutDimmableLightsHasNoGroups() {
        val onlyPlug = """{"data":[{"id":"l-plug","owner":{"rid":"d4","rtype":"device"},"metadata":{"name":"Plug"},"on":{"on":true}}]}"""
        assertTrue(HueJson.buildGroups(HueJson.parseLights(onlyPlug), roomsJson, zonesJson, homeJson).isEmpty())
    }

    @Test
    fun pairingWaitsForTheButtonThenReturnsTheKey() {
        assertThrows(HueException.LinkButtonNotPressed::class.java) {
            HueJson.parsePairing("""[{"error":{"type":101,"address":"","description":"link button not pressed"}}]""")
        }
        assertEquals(
            "abc123",
            HueJson.parsePairing("""[{"success":{"username":"abc123","clientkey":"0011"}}]"""),
        )
    }

    @Test
    fun otherPairingAnswersAreErrors() {
        val refused = assertThrows(HueException.Api::class.java) {
            HueJson.parsePairing("""[{"error":{"type":7,"address":"/devicetype","description":"invalid value"}}]""")
        }
        assertEquals(7, refused.status)
        assertEquals("invalid value", refused.message)

        assertThrows(HueException.Api::class.java) { HueJson.parsePairing("not json") }
        assertThrows(HueException.Api::class.java) { HueJson.parsePairing("[]") }
    }

    @Test
    fun bridgeConfigIsReadAndTheIdLowercased() {
        val config = HueJson.parseConfig(
            """{"name":"Hue Bridge","datastoreversion":"199","swversion":"1978827000","apiversion":"1.78.0",
               "mac":"00:17:88:1a:2b:3c","bridgeid":"001788FFFE1A2B3C","factorynew":false,
               "replacesbridgeid":null,"modelid":"BSB002","starterkitid":""}""",
        )
        assertEquals("Hue Bridge", config.name)
        assertEquals("001788fffe1a2b3c", config.bridgeId)
        assertEquals("BSB002", config.modelId)
        assertEquals("1.78.0", config.apiVersion)
        assertEquals("1978827000", config.swVersion)
    }

    @Test
    fun somethingThatIsNotABridgeIsRejected() {
        assertThrows(HueException.Api::class.java) { HueJson.parseConfig("""{"hello":"world"}""") }
        assertThrows(HueException.Api::class.java) { HueJson.parseConfig("<html></html>") }
    }

    @Test
    fun theLookupServiceAnswerIsRead() {
        val found = HueJson.parseCloudDiscovery(
            """[{"id":"001788FFFE1A2B3C","internalipaddress":"192.168.1.20","port":443},{"id":"broken"}]""",
        )
        assertEquals(listOf("001788fffe1a2b3c" to "192.168.1.20"), found)
    }

    @Test
    fun errorTextIsTakenFromAnAnswer() {
        assertEquals(
            "device (light) is \"soft off\"",
            HueJson.errorDescription("""{"errors":[{"description":"device (light) is \"soft off\""}],"data":[]}"""),
        )
        assertNull(HueJson.errorDescription("""{"errors":[],"data":[]}"""))
        assertNull(HueJson.errorDescription("oops"))
    }

    @Test
    fun commandBodiesAreWrittenAsCompactJson() {
        val body = linkedMapOf(
            "on" to mapOf("on" to true),
            "dimming" to mapOf("brightness" to 55.5),
            "color" to mapOf("xy" to linkedMapOf("x" to 0.3127, "y" to 0.329)),
            "dynamics" to mapOf("duration" to 400),
        )
        assertEquals(
            """{"on":{"on":true},"dimming":{"brightness":55.5},"color":{"xy":{"x":0.3127,"y":0.329}},"dynamics":{"duration":400}}""",
            HueJson.encode(body),
        )
        assertEquals("""{"devicetype":"light_of_dot#android"}""", HueJson.encode(mapOf("devicetype" to "light_of_dot#android")))
        assertEquals("""{"a":[1,"two",null,false],"b":100.0}""", HueJson.encode(linkedMapOf("a" to listOf(1, "two", null, false), "b" to 100.0)))
    }
}
