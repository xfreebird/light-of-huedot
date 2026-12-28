package com.lightofdot.app.playback

import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.shows.HueShowOutput

/**
 * How every light was before any show touched it, so that it can be put back (spec/rooms.md, section 3).
 *
 * A record belongs to a light, not to a place. That is what lets it move: when another place takes a light
 * over, the record stays where it is and the new place puts the light back to what it was before any show.
 *
 * A light that is on its way back keeps its record until the command that puts it back has gone out. A show
 * that starts on it in that moment takes the record over, where asking the bridge would get the colours of
 * the show that has just stopped.
 */
class LightRecords {
    /** The lights a show is driving, or is about to. */
    private val held = LinkedHashMap<String, HueLight>()

    /** The lights being put back: what they were, and the command that says so and is still waiting. */
    private val leaving = LinkedHashMap<String, Pair<HueLight, HueCommand>>()

    /** Those of [lightIds] of which nothing is known yet, so the bridge has to be asked. */
    fun missing(lightIds: Collection<String>): List<String> = lightIds.filter { it !in held && it !in leaving }

    /**
     * A show starts on [lightIds]. A light that has a record keeps it, whichever place had it before; the
     * others are recorded as [fresh] describes them, the answer of the bridge.
     */
    fun take(lightIds: Collection<String>, fresh: Collection<HueLight>) {
        val asked = fresh.associateBy { it.id }
        for (id in lightIds) {
            if (id in held) continue
            val record = leaving.remove(id)?.first ?: asked[id] ?: continue
            held[id] = record
        }
    }

    /**
     * The show on [lightIds] is over: returns the commands that put those lights back. Each record is kept
     * until [settled] hears that its command went out.
     */
    fun release(lightIds: Collection<String>): List<HueCommand> {
        val commands = ArrayList<HueCommand>()
        for (id in lightIds) {
            val record = held.remove(id) ?: leaving[id]?.first ?: continue
            val command = HueShowOutput.restoreCommand(record)
            leaving[id] = record to command
            commands += command
        }
        return commands
    }

    /** The show on [lightIds] is over and the lights stay as they are. */
    fun forget(lightIds: Collection<String>) {
        for (id in lightIds) {
            held.remove(id)
            leaving.remove(id)
        }
    }

    /** [command] went out, or failed for good. If it was putting a light back, that light is done with. */
    fun settled(command: HueCommand) {
        if (command.isGroup) return
        // By what it says, not by which object it is: the queue folds a command into one that waits.
        if (leaving[command.id]?.second == command) leaving.remove(command.id)
    }

    /** The commands that were to put lights back will never go out, for example because the bridge changed. */
    fun forgetLeaving() {
        leaving.clear()
    }

    /** How the light was before any show, while a show drives it or it is on its way back. */
    fun of(lightId: String): HueLight? = held[lightId] ?: leaving[lightId]?.first

    /** True while a show drives the light, false once it is on its way back or was never touched. */
    fun isHeld(lightId: String): Boolean = lightId in held
}
