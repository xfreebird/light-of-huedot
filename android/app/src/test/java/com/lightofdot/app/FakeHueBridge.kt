package com.lightofdot.app

import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueException
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.hue.HueScene
import com.lightofdot.app.playback.CarryingBridge
import kotlinx.coroutines.delay

/**
 * A bridge that is not there, for the tests of shows that go on without the app. It keeps scenes and lights
 * and answers requests the way a real bridge was seen to (spec/on-the-bridge.md, section 8):
 *
 * - a scene is made by a `POST`, and the bridge names it;
 * - a recall with `dynamic_palette` makes the scene play and every light of it drift, and switches a light
 *   on that was off; a recall with `static` ends that;
 * - writing into a scene that plays makes it `inactive`, and the lights drift on;
 * - a command to one light ends the drift in that light and makes the scene `inactive`; the other lights
 *   drift on. Colour and brightness without `on` leave a light that is off as it is;
 * - a command to a room changes nothing about the scene or the drift;
 * - deleting a scene does not stop its lights.
 */
class FakeHueBridge(
    lights: List<HueLight>,
    override val rooms: List<HueGroup>,
    private val clock: () -> Long = { 0L },
) : CarryingBridge {

    class Scene(
        val id: String,
        val group: String,
        var appdata: String?,
        var lightIds: List<String>,
        var active: String = "inactive",
        var name: String = "",
        var speed: Double? = null,
    )

    /** A request that reached the bridge, and when. */
    data class Heard(val atMs: Long, val command: HueCommand) {
        val isAboutAScene: Boolean get() = command.resource == HueCommand.SCENE
        val isRecall: Boolean get() = isAboutAScene && "recall" in command.body
    }

    val scenes = LinkedHashMap<String, Scene>()
    val lights = LinkedHashMap<String, HueLight>().apply { for (light in lights) put(light.id, light) }

    /** Everything it was told, in the order it arrived. What it refused is not among it. */
    val heard = ArrayList<Heard>()

    /** It answers nothing: it is switched off, or the network is gone. */
    var down = false

    /** The requests it refuses, as a bridge refuses what it does not understand. */
    var refuses: (HueCommand) -> Boolean = { false }

    /** A mark written into a scene that exists is answered as done, and is not kept. */
    var ignoresMarks = false

    /** After a scene that exists was written, so many readings still show the mark it had before. */
    var staleReadings = 0
    private val stale = HashMap<String, Pair<String?, Int>>()

    /** How often it was asked for its scenes, and for its lights. */
    var askedForScenes = 0

    /** How long it takes to answer with its scenes. */
    var scenesTakeMs = 0L
    var askedForLights = 0

    /** Called when a scene has been made, for another device to make one in the same moment. */
    var onMade: (Scene) -> Unit = {}
    private var made = 0

    fun put(scene: Scene) {
        scenes[scene.id] = scene
    }

    override suspend fun scenes(): List<HueScene> {
        if (down) throw HueException.Unreachable()
        askedForScenes += 1
        if (scenesTakeMs > 0) delay(scenesTakeMs)
        return scenes.values.map { HueScene(it.id, it.group, it.name, shownMark(it), it.active, it.lightIds) }
    }

    private fun shownMark(scene: Scene): String? {
        val (old, left) = stale[scene.id] ?: return scene.appdata
        if (left > 1) stale[scene.id] = old to left - 1 else stale.remove(scene.id)
        return old
    }

    override suspend fun lights(): List<HueLight> {
        if (down) throw HueException.Unreachable()
        askedForLights += 1
        return lights.values.toList()
    }

    /** One write, as the queue of the bridge sends it. */
    fun send(command: HueCommand) {
        if (down) throw HueException.Unreachable()
        if (refuses(command)) throw HueException.Api(400, "The bridge refused the request")
        when (command.resource) {
            HueCommand.SCENE -> aboutAScene(command)
            HueCommand.LIGHT -> toALight(command)
            // A command to a room: scene and lights go on.
            else -> Unit
        }
        heard += Heard(clock(), command)
    }

    private fun aboutAScene(command: HueCommand) {
        if (command.method == HueCommand.POST) {
            val group = (command.body["group"] as Map<*, *>)["rid"] as String
            val scene = Scene("scene-${++made}", group, appdata = null, lightIds = emptyList())
            write(scene, command.body)
            scenes[scene.id] = scene
            onMade(scene)
            return
        }
        val scene = scenes[command.id] ?: throw HueException.Api(404, "There is no such scene")
        val recall = command.body["recall"] as? Map<*, *>
        when {
            command.method == HueCommand.DELETE -> scenes.remove(scene.id)
            recall == null -> {
                val old = scene.appdata
                write(scene, command.body)
                if (ignoresMarks) scene.appdata = old
                if (staleReadings > 0) stale[scene.id] = old to staleReadings
                scene.active = "inactive"
            }
            command.body.size > 1 -> throw HueException.Api(400, "Recall cannot be combined with anything else")
            recall["action"] == "dynamic_palette" -> {
                scene.active = "dynamic_palette"
                for (id in scene.lightIds) lights[id]?.let { lights[id] = it.copy(isOn = true, drifts = it.canDrift) }
            }
            else -> {
                scene.active = "static"
                for (id in scene.lightIds) lights[id]?.let { lights[id] = it.copy(isOn = true, drifts = false) }
            }
        }
    }

    private fun write(scene: Scene, body: Map<String, Any>) {
        (body["metadata"] as? Map<*, *>)?.let { metadata ->
            scene.name = metadata["name"] as String
            scene.appdata = metadata["appdata"] as String?
        }
        (body["actions"] as? List<*>)?.let { actions ->
            scene.lightIds = actions.map { ((it as Map<*, *>)["target"] as Map<*, *>)["rid"] as String }
        }
        (body["speed"] as? Double)?.let { scene.speed = it }
    }

    private fun toALight(command: HueCommand) {
        val light = lights[command.id] ?: throw HueException.Api(404, "There is no such light")
        val on = (command.body["on"] as? Map<*, *>)?.get("on") as? Boolean
        val brightness = (command.body["dimming"] as? Map<*, *>)?.get("brightness") as? Double
        val xy = (command.body["color"] as? Map<*, *>)?.get("xy") as? Map<*, *>
        lights[light.id] = light.copy(
            isOn = on ?: light.isOn,
            brightness = brightness ?: light.brightness,
            x = xy?.get("x") as? Double ?: light.x,
            y = xy?.get("y") as? Double ?: light.y,
            drifts = false,
        )
        for (scene in scenes.values) {
            if (light.id in scene.lightIds && scene.active == "dynamic_palette") scene.active = "inactive"
        }
    }

    /** What it heard about scenes, and what it heard that was said to lights or rooms. */
    val aboutScenes: List<Heard> get() = heard.filter { it.isAboutAScene }
    val recalls: List<Heard> get() = heard.filter { it.isRecall }

    fun toLight(id: String): List<HueCommand> =
        heard.map { it.command }.filter { it.resource == HueCommand.LIGHT && it.id == id }
}
