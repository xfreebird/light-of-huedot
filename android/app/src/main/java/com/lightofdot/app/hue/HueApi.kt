package com.lightofdot.app.hue

import com.lightofdot.app.l10n.L10n

/**
 * The handful of bridge calls the app makes. [appKey] is the key the bridge handed out at pairing; the calls
 * made before pairing ([fetchConfig], [createAppKey]) work without one.
 */
class HueApi(private val transport: HueTransport, private val appKey: String? = null) {

    /** Who is at this address? Needs no key. */
    suspend fun fetchConfig(): BridgeConfig {
        val response = transport.request("GET", "/api/0/config")
        requireSuccess(response)
        return HueJson.parseConfig(response.body)
    }

    /**
     * Asks the bridge for an application key. Throws [HueException.LinkButtonNotPressed] until the user has
     * pressed the bridge's button.
     */
    suspend fun createAppKey(): String {
        val response = transport.request("POST", "/api", body = HueJson.encode(mapOf("devicetype" to DEVICE_TYPE)))
        requireSuccess(response)
        return HueJson.parsePairing(response.body)
    }

    suspend fun fetchLights(): List<HueLight> = HueJson.parseLights(get("light"))

    suspend fun fetchGroups(lights: List<HueLight>): List<HueGroup> {
        val rooms = get("room")
        val zones = get("zone")
        // "All lights" still works light by light if the bridge will not describe its home group.
        val home = try {
            get("bridge_home")
        } catch (e: HueException.Api) {
            null
        }
        return HueJson.buildGroups(lights, rooms, zones, home)
    }

    /** The bridge's scenes, of every room and zone and of every app. */
    suspend fun fetchScenes(): List<HueScene> = HueJson.parseScenes(get("scene"))

    /**
     * Sends one write: a `PUT` to a light, a room or a scene, or the `POST` that makes a scene and the `DELETE`
     * that removes one. A scene takes the bridge longer than a light does (making one took 1.3 s on a real
     * bridge), so a request about a scene is given more time.
     */
    suspend fun send(command: HueCommand) {
        val made = command.method == HueCommand.POST
        val response = transport.request(
            method = command.method,
            path = "/clip/v2/resource/${command.resource}" + if (made) "" else "/${command.id}",
            body = if (command.method == HueCommand.DELETE) null else HueJson.encode(command.body),
            headers = keyHeader(),
            readTimeoutMs = if (command.resource == HueCommand.SCENE) {
                HueTransport.DEFAULT_READ_TIMEOUT_MS
            } else {
                HueTransport.COMMAND_READ_TIMEOUT_MS
            },
        )
        requireSuccess(response)
    }

    private suspend fun get(resource: String): String {
        val response = transport.request("GET", "/clip/v2/resource/$resource", headers = keyHeader())
        requireSuccess(response)
        return response.body
    }

    private fun keyHeader(): Map<String, String> =
        appKey?.let { mapOf("hue-application-key" to it) } ?: emptyMap()

    private fun requireSuccess(response: HttpResponse) {
        when (response.status) {
            in 200..299 -> return
            401, 403 -> throw HueException.Unauthorized()
            429, 503 -> throw HueException.RateLimited()
            else -> throw HueException.Api(
                response.status,
                HueJson.errorDescription(response.body) ?: L10n.hueErrorStatus(response.status),
            )
        }
    }

    companion object {
        /** How this app introduces itself to the bridge: application name, then device. */
        const val DEVICE_TYPE = "light_of_dot#android"
    }
}
