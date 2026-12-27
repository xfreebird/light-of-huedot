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

    /** Sends what [frame] asks for and returns how many commands that took. */
    fun apply(frame: RenderedFrame): Int {
        var commands = 0
        val all = frame.all
        if (all != null) {
            val groupId = groupedLightId
            if (groupId != null && lights.size > 1) {
                submit(groupCommand(groupId, all))
                commands += 1
            } else {
                for (light in lights) if (send(light, all)) commands += 1
            }
        }
        for ((index, command) in frame.dots) {
            val light = lights.getOrNull(index) ?: continue
            if (send(light, command)) commands += 1
        }
        return commands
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

        /** Engine brightness (0..1) as the bridge's percentage: 1..100, one decimal. */
        fun percent(brightness: Double): Double =
            ((brightness * 100.0).coerceIn(1.0, 100.0) * 10.0).roundToLong() / 10.0

        private fun duration(transitionMs: Double): Int = transitionMs.roundToInt().coerceAtLeast(0)

        /** Puts a light back the way [light] describes it, as it was before the show began. */
        fun restoreCommand(light: HueLight): HueCommand {
            val body = LinkedHashMap<String, Any>()
            if (!light.isOn) {
                body["on"] = mapOf("on" to false)
                return HueCommand(HueCommand.LIGHT, light.id, body)
            }
            body["on"] = mapOf("on" to true)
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
