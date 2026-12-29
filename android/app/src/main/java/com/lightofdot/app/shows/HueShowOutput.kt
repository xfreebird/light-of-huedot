package com.lightofdot.app.shows

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueLight
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * Turns engine frames into bridge commands for a fixed list of lights (dot `i` is `lights[i]`).
 *
 * Every setting in a command costs the bridge a separate radio message, so only what actually changed since
 * the last command to that light is sent.
 */
class HueShowOutput(
    private val lights: List<HueLight>,
    private val groupedLightId: String?,
    /** A clock that only runs forward, in milliseconds: how long ago a light was told something. */
    private val clock: () -> Long = { System.nanoTime() / 1_000_000 },
    private val submit: (HueCommand) -> Unit,
) {
    /** What a light was last told, as far as we know. Null means "not known". */
    private class Sent {
        var on: Boolean? = null
        var brightness: Double? = null
        var x: Double? = null
        var y: Double? = null
        var mirek: Int? = null

        fun forget() {
            on = null
            brightness = null
            x = null
            y = null
            mirek = null
        }
    }

    private val sent: Map<String, Sent> = lights.associate { it.id to Sent() }

    /** What the show last asked of a light, and when. */
    private class Told(val command: DotCommand, val atMs: Long)

    private val told = HashMap<String, Told>()

    /** The next frame for every dot goes to each light by itself, whether or not the room has a group. */
    private var eachLightNext = false

    /**
     * The lights may be drifting through the colours of a scene, because a bridge carried a show on
     * (spec/on-the-bridge.md). A command to a light ends its drift; a command to the room was seen to leave
     * it alone. So the next frame for every dot reaches each light by itself.
     */
    fun reachEachLightNext() {
        eachLightNext = true
    }

    /**
     * The lights are no longer known to be what the show last told them: the place was about to be handed
     * over to the bridge, and its lights may have begun to drift. Every light is told everything again.
     */
    fun startOver() {
        sent.values.forEach { it.forget() }
        eachLightNext = true
    }

    /** Sends what [frame] asks for and returns how many commands that took. */
    fun apply(frame: RenderedFrame): Int {
        var commands = 0
        val all = frame.all
        val now = clock()
        if (all != null) {
            for (light in lights) told[light.id] = Told(all, now)
            val groupId = groupedLightId
            if (groupId != null && lights.size > 1 && !eachLightNext) {
                submit(groupCommand(groupId, all))
                commands += 1
            } else {
                for (light in lights) if (send(light, all)) commands += 1
            }
            eachLightNext = false
        }
        for ((index, command) in frame.dots) {
            val light = lights.getOrNull(index) ?: continue
            told[light.id] = Told(command, now)
            if (send(light, command)) commands += 1
        }
        return commands
    }

    /**
     * Tells every light once more what the show last told it, complete, each by itself: another device that
     * played here may have sent a last colour after this show had begun (spec/on-the-bridge.md, section 9). A
     * light fades over what is left of its fade, and never faster than [TELL_AGAIN_MS].
     */
    fun tellAgain() {
        val now = clock()
        for (light in lights) {
            val last = told[light.id] ?: continue
            val left = last.command.transitionMs - (now - last.atMs)
            sent[light.id]?.forget()
            send(light, last.command.copy(transitionMs = maxOf(left, TELL_AGAIN_MS)))
        }
    }

    /** Call when [command] did not reach the bridge: the next command to those lights is then complete again. */
    fun forget(command: HueCommand) {
        if (command.isGroup) sent.values.forEach { it.forget() } else sent[command.id]?.forget()
    }

    private fun send(light: HueLight, command: DotCommand): Boolean {
        val memory = sent[light.id] ?: return false
        val body = LinkedHashMap<String, Any>()
        val state = command.state
        if (state.brightness <= OFF_THRESHOLD) {
            if (memory.on != false) {
                body["on"] = mapOf("on" to false)
                // A lamp that was switched off gets its full state again when it comes back.
                memory.forget()
                memory.on = false
            }
        } else {
            if (memory.on != true) {
                body["on"] = mapOf("on" to true)
                memory.on = true
            }
            val percent = percent(state.brightness)
            val before = memory.brightness
            if (before == null || abs(before - percent) >= BRIGHTNESS_THRESHOLD) {
                body["dimming"] = mapOf("brightness" to percent)
                memory.brightness = percent
            }
            if (light.supportsColor) {
                val xy = DotColor.toXy(state.color)
                val beforeX = memory.x
                val beforeY = memory.y
                if (beforeX == null || beforeY == null ||
                    abs(beforeX - xy.x) >= XY_THRESHOLD || abs(beforeY - xy.y) >= XY_THRESHOLD
                ) {
                    body["color"] = mapOf("xy" to mapOf("x" to xy.x, "y" to xy.y))
                    memory.x = xy.x
                    memory.y = xy.y
                }
            } else if (light.supportsColorTemperature) {
                val mirek = DotColor.toMirek(state.color, light.mirekMin, light.mirekMax)
                if (memory.mirek != mirek) {
                    body["color_temperature"] = mapOf("mirek" to mirek)
                    memory.mirek = mirek
                }
            }
        }
        if (body.isEmpty()) return false
        body["dynamics"] = mapOf("duration" to duration(command.transitionMs))
        submit(HueCommand(HueCommand.LIGHT, light.id, body))
        return true
    }

    private fun groupCommand(groupId: String, command: DotCommand): HueCommand {
        val body = LinkedHashMap<String, Any>()
        val state = command.state
        if (state.brightness <= OFF_THRESHOLD) {
            body["on"] = mapOf("on" to false)
            for (memory in sent.values) {
                memory.forget()
                memory.on = false
            }
        } else {
            val percent = percent(state.brightness)
            val xy = DotColor.toXy(state.color)
            if (sent.values.any { it.on != true }) body["on"] = mapOf("on" to true)
            body["dimming"] = mapOf("brightness" to percent)
            if (lights.any { it.supportsColor }) body["color"] = mapOf("xy" to mapOf("x" to xy.x, "y" to xy.y))
            for (light in lights) {
                val memory = sent[light.id] ?: continue
                memory.on = true
                memory.brightness = percent
                if (light.supportsColor) {
                    memory.x = xy.x
                    memory.y = xy.y
                }
                // A room command carries no colour temperature, so white-only lamps get theirs next time.
                memory.mirek = null
            }
        }
        body["dynamics"] = mapOf("duration" to duration(command.transitionMs))
        return HueCommand(HueCommand.GROUPED_LIGHT, groupId, body)
    }

    companion object {
        private const val OFF_THRESHOLD = 0.001
        private const val BRIGHTNESS_THRESHOLD = 0.5
        private const val XY_THRESHOLD = 0.002
        private const val RESTORE_TRANSITION_MS = 400

        /** The shortest fade of what is told a second time. */
        const val TELL_AGAIN_MS = 400.0

        /** Engine brightness (0..1) as the bridge's percentage: 1..100, one decimal. */
        fun percent(brightness: Double): Double =
            ((brightness * 100.0).coerceIn(1.0, 100.0) * 10.0).roundToLong() / 10.0

        private fun duration(transitionMs: Double): Int = transitionMs.roundToInt().coerceAtLeast(0)

        /**
         * Puts a light back the way [light] describes it, as it was before the show began: its colour and its
         * brightness, always, also for a light that was off. Writing its state is what ends the drift in a
         * light that a bridge carried a show on with (spec/on-the-bridge.md, section 6). A light that was on
         * is switched on with it. One that was off is switched off afterwards, with [offCommand], and not in
         * this command.
         */
        fun restoreCommand(light: HueLight): HueCommand = stateCommand(light, switchOn = light.isOn)

        /**
         * Gives a light the colour and the brightness [light] describes without switching it on or off. That
         * ends its drift, also in a light that someone switched off and that would drift again when switched
         * on.
         */
        fun stillCommand(light: HueLight): HueCommand = stateCommand(light, switchOn = false)

        /** Switches a light off: the second half of putting back a light that was off before the show. */
        fun offCommand(lightId: String): HueCommand =
            HueCommand(HueCommand.LIGHT, lightId, mapOf("on" to mapOf("on" to false)))

        private fun stateCommand(light: HueLight, switchOn: Boolean): HueCommand {
            val body = LinkedHashMap<String, Any>()
            if (switchOn) body["on"] = mapOf("on" to true)
            if (light.supportsDimming) {
                body["dimming"] = mapOf("brightness" to light.brightness.coerceIn(1.0, 100.0))
            }
            val mirek = light.mirek
            val x = light.x
            val y = light.y
            if (mirek != null && light.supportsColorTemperature) {
                body["color_temperature"] = mapOf("mirek" to mirek)
            } else if (x != null && y != null && light.supportsColor) {
                body["color"] = mapOf("xy" to mapOf("x" to x, "y" to y))
            }
            body["dynamics"] = mapOf("duration" to RESTORE_TRANSITION_MS)
            return HueCommand(HueCommand.LIGHT, light.id, body)
        }
    }
}
