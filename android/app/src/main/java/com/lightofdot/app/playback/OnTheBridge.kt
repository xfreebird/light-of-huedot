package com.lightofdot.app.playback

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueJson
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.hue.HueScene
import com.lightofdot.app.shows.BridgeColour
import com.lightofdot.app.shows.BridgeShow
import com.lightofdot.app.shows.HueShowOutput
import kotlin.random.Random

/**
 * The words the app and a bridge exchange so that a show goes on without the app (spec/on-the-bridge.md):
 * what the scene the app keeps in a room looks like, how it is recalled, and what the app decides when it
 * runs again and finds a place it handed over. Nothing here talks to a bridge.
 */
object OnTheBridge {
    /** The name of the scene the app keeps in each room or zone it has played in. */
    const val SCENE_NAME = "Light of Huedot"

    /** What the `appdata` of the app's own scenes begins with. The mark of the show last put in follows it. */
    const val OURS = "lohd."

    const val MARK_LENGTH = 11
    private const val MARK_LETTERS = "abcdefghijklmnopqrstuvwxyz0123456789"

    /** How long the lights take to go over to drifting when a place is handed over. */
    const val RECALL_MS = 2_000

    // The requests about one scene that wait side by side in the queue (HueCommand.slot).
    private const val WRITE = "write"
    private const val RECALL = "recall"
    private const val DELETE = "delete"
    private const val MAKE = "make"

    /** A mark for a show that starts in a place: eleven characters out of a…z and 0…9, new each time. */
    fun newMark(random: Random = Random.Default): String =
        String(CharArray(MARK_LENGTH) { MARK_LETTERS[random.nextInt(MARK_LETTERS.length)] })

    /** What a scene carries as `appdata` while the show with this mark is the one last put into it. */
    fun appdata(mark: String): String = OURS + mark

    /** Whether a scene is the app's own. The app never changes or deletes any other. */
    val HueScene.isOurs: Boolean get() = appdata?.startsWith(OURS) == true

    /** The app's scene of a room or zone: of several, the one whose id comes first in order. */
    fun sceneOf(groupId: String, scenes: List<HueScene>): HueScene? = oursOf(groupId, scenes).firstOrNull()

    /** Every scene of the app's own in a room or zone, in the order of their ids. */
    fun oursOf(groupId: String, scenes: List<HueScene>): List<HueScene> =
        scenes.filter { it.groupId == groupId && it.isOurs }.sortedBy { it.id }

    // region What goes into the scene

    /**
     * What is written into the scene when a show starts in a place, in one request (section 2): an action for
     * each light the show drives, the show's colours and pace, and the name with the new mark. [lights] are
     * in the place's order: light number k starts from colour number k modulo their count, and a light
     * without colour gets the brightness alone.
     */
    fun content(lights: List<HueLight>, show: BridgeShow, mark: String): Map<String, Any> {
        val mean = HueShowOutput.percent(show.meanBrightness)
        val actions = lights.mapIndexed { k, light ->
            val action = LinkedHashMap<String, Any>()
            action["on"] = mapOf("on" to true)
            action["dimming"] = mapOf("brightness" to mean)
            if (light.supportsColor) action["color"] = xy(show.colours[k % show.colours.size])
            linkedMapOf("target" to linkedMapOf("rid" to light.id, "rtype" to HueCommand.LIGHT), "action" to action)
        }
        val palette = linkedMapOf(
            "color" to show.colours.map { colour ->
                linkedMapOf("color" to xy(colour), "dimming" to mapOf("brightness" to HueShowOutput.percent(colour.brightness)))
            },
            "dimming" to listOf(mapOf("brightness" to mean)),
            "color_temperature" to emptyList<Any>(),
            "effects" to emptyList<Any>(),
        )
        return linkedMapOf(
            "actions" to actions,
            "palette" to palette,
            "speed" to show.sceneSpeed,
            "metadata" to metadata(mark),
        )
    }

    private fun metadata(mark: String): Map<String, Any> = linkedMapOf("name" to SCENE_NAME, "appdata" to appdata(mark))

    private fun xy(colour: BridgeColour): Map<String, Any> {
        val point = DotColor.toXy(colour.rgb)
        return mapOf("xy" to linkedMapOf("x" to point.x, "y" to point.y))
    }

    /** Makes the app's scene of a room or zone, with a show in it: the same content in a `POST`, with the group. */
    fun make(groupId: String, kind: GroupKind, lights: List<HueLight>, show: BridgeShow, mark: String): HueCommand {
        val body = LinkedHashMap(content(lights, show, mark))
        body["group"] = linkedMapOf("rid" to groupId, "rtype" to if (kind == GroupKind.ZONE) "zone" else "room")
        body["auto_dynamic"] = false
        return HueCommand(HueCommand.SCENE, "", body, method = HueCommand.POST, slot = "$MAKE/$groupId")
    }

    /** Writes a show into the app's scene. */
    fun write(sceneId: String, lights: List<HueLight>, show: BridgeShow, mark: String): HueCommand =
        HueCommand(HueCommand.SCENE, sceneId, content(lights, show, mark), slot = WRITE)

    /**
     * Says that a show has started in a place whose show is not put into the scene, because it listens: the
     * scene gets the new mark, and nothing else in it changes (section 9).
     */
    fun say(sceneId: String, mark: String): HueCommand =
        HueCommand(HueCommand.SCENE, sceneId, mapOf("metadata" to metadata(mark)), slot = WRITE)

    /** Hands a place over: one request, and nothing else in it. The lights begin to drift through the colours. */
    fun handOver(sceneId: String): HueCommand = HueCommand(
        HueCommand.SCENE,
        sceneId,
        mapOf("recall" to linkedMapOf("action" to HueJson.DRIFTING, "duration" to RECALL_MS)),
        slot = RECALL,
    )

    /** Ends the drift and leaves the lights in the show's colours: Stop, when the lights are not put back. */
    fun still(sceneId: String): HueCommand =
        HueCommand(HueCommand.SCENE, sceneId, mapOf("recall" to mapOf("action" to "static")), slot = RECALL)

    /** Deletes a scene of the app's own: one too many in a room, or all of a bridge that is disconnected. */
    fun delete(sceneId: String): HueCommand =
        HueCommand(HueCommand.SCENE, sceneId, emptyMap(), method = HueCommand.DELETE, slot = DELETE)

    // endregion

    // region Taking over

    /** The app's scene of a place as the bridge has it now. */
    data class SceneNow(val appdata: String?, val active: String)

    /** One light of the place now: is it on, does it still drift, can it drift at all. */
    data class LightNow(val on: Boolean, val drifts: Boolean, val can: Boolean)

    /**
     * What became of a place the app handed over. Either the show is [playing] there still, or it is over;
     * then [still] are the lights, by position, that keep drifting and are given the colour and the
     * brightness they had before the show.
     */
    data class TakeOver(val playing: Boolean, val still: List<Int> = emptyList())

    /**
     * The decision of section 5. [mark] is the one the app remembered, [scene] its scene in that place as the
     * bridge has it now, or null when it is gone, and [other] says whether another scene that has one of
     * these lights reports `dynamic_palette`.
     *
     * 1. The scene carries another mark: over. Another device has put its own show there. Nothing is touched.
     * 2. The scene plays: playing.
     * 3. Otherwise someone has used the lights since. Another scene with one of these lights drifts: over,
     *    nothing is touched. Every light is on, every one that can drift does and at least one does: playing,
     *    a room that was switched off and on again. Anything else: over, and each light that still drifts is
     *    stilled.
     */
    fun takeOver(mark: String, scene: SceneNow?, other: Boolean, lights: List<LightNow>): TakeOver {
        if (scene != null && scene.appdata != appdata(mark)) return TakeOver(playing = false)
        if (scene != null && scene.active == HueJson.DRIFTING) return TakeOver(playing = true)
        if (other) return TakeOver(playing = false)
        val drifting = lights.indices.filter { lights[it].drifts }
        val allOn = lights.all { it.on }
        val allThatCan = lights.all { !it.can || it.drifts }
        if (lights.isNotEmpty() && allOn && allThatCan && drifting.isNotEmpty()) return TakeOver(playing = true)
        return TakeOver(playing = false, still = drifting)
    }

    /**
     * The same decision for a place, from the two answers of its bridge: all its scenes and all its lights.
     * [groupId] is the room or zone, [before] the lights of the place as they were before the show. A light
     * the bridge no longer has counts as off.
     */
    fun takeOver(mark: String, groupId: String, before: List<HueLight>, scenes: List<HueScene>, lights: List<HueLight>): TakeOver {
        val ours = sceneOf(groupId, scenes)
        val ids = before.map { it.id }.toSet()
        val other = scenes.any { it.id != ours?.id && it.active == HueJson.DRIFTING && it.lightIds.any { id -> id in ids } }
        val now = lights.associateBy { it.id }
        val states = before.map { light ->
            val current = now[light.id]
            LightNow(on = current?.isOn == true, drifts = current?.drifts == true, can = current?.canDrift == true)
        }
        return takeOver(mark, ours?.let { SceneNow(it.appdata, it.active) }, other, states)
    }

    // endregion

    // region Two devices, one room

    /**
     * What this app wrote over in its scene of a room or zone: the marks that were there before ([old]), and its
     * own that took their place. A bridge may go on showing an old mark for a while, or not take a new one into a
     * scene that exists; an old mark must not pass for another device (section 9).
     */
    data class Replaced(val old: Set<String>, val mark: String) {
        /** The same after [next] took the place of what the scene carried, which was [before]. */
        fun then(before: String, next: String) = Replaced(old + mark + before - next, next)
    }

    /**
     * The scenes with the mark this app wrote where the bridge still shows one that was written over.
     * [replaced] is asked by the room or zone. No other device ever writes a mark a second time: every start
     * makes a new one.
     */
    fun asWritten(scenes: List<HueScene>, replaced: (groupId: String) -> Replaced?): List<HueScene> = scenes.map { scene ->
        val own = if (scene.isOurs) replaced(scene.groupId) else null
        if (own != null && markOf(scene) in own.old) scene.copy(appdata = appdata(own.mark)) else scene
    }

    /** The mark in a scene of the app's own. */
    fun markOf(scene: HueScene): String = scene.appdata.orEmpty().removePrefix(OURS)

    /** What a look at a bridge's scenes comes to for a place: whether it gives way, and the marks to remember. */
    data class Look(val givesWay: Boolean, val remembered: Map<String, String>)

    /**
     * Whether a place this app plays gives way to a show that another device started (section 9). The app's
     * scenes that count are those that share one of the place's [lights], and the place's own ([ownScenes])
     * in any case. [written] is the mark this start wrote into each of the place's own scenes,
     * [marksOfThisRun] every mark this run of the app has written, and [remembered] the marks of the look
     * before, null for the first look.
     *
     * The first look remembers. It gives way only when a scene this start was written into carries another
     * mark already. Every further look gives way when a scene carries another mark than the remembered one, or
     * is new. A mark of this run never makes a place give way, and a scene that is gone changes nothing.
     */
    fun look(
        lights: Set<String>,
        ownScenes: Set<String>,
        written: Map<String, String>,
        marksOfThisRun: Set<String>,
        remembered: Map<String, String>?,
        scenes: List<HueScene>,
    ): Look {
        val now = scenes
            .filter { it.isOurs && (it.id in ownScenes || it.lightIds.any { light -> light in lights }) }
            .associate { it.id to markOf(it) }
        val givesWay = now.any { (id, mark) ->
            val expected = if (remembered == null) written[id] ?: mark else remembered[id]
            mark != expected && mark !in marksOfThisRun
        }
        return Look(givesWay, now)
    }

    // endregion
}
