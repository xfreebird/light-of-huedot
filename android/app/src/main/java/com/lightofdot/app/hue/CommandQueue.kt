package com.lightofdot.app.hue

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Feeds commands to the bridge no faster than it can pass them on to the lamps.
 *
 * - One send every [intervalMs]; room-wide (`grouped_light`) sends at least [groupIntervalMs] apart.
 * - At most [maxInFlight] requests waiting for an answer.
 * - A newer command for a light that still has one waiting is folded into it, so a backlog never plays out
 *   stale states; the waiting command keeps its place in the line.
 * - A failed command is reported and dropped; "too many requests" also pauses sending for [backoffMs].
 *
 * There is one queue for the bridge however many places play. Every light has at most one command waiting and
 * a waiting command keeps its place, so the lights of all places take turns and no place starves another.
 *
 * Pacing uses coroutine delays only (never the wall clock), so tests can drive it with virtual time. All
 * calls and callbacks happen on [scope]'s dispatcher, which must be single-threaded (the main thread in the
 * app).
 */
class CommandQueue(
    private val scope: CoroutineScope,
    private val send: suspend (HueCommand) -> Unit,
    private val onFailure: (HueCommand, Throwable) -> Unit = { _, _ -> },
    private val onSuccess: (HueCommand) -> Unit = {},
    private val intervalMs: Long = 125,
    private val groupIntervalMs: Long = 1_000,
    private val maxInFlight: Int = 3,
    private val backoffMs: Long = 1_000,
) {
    private val pending = LinkedHashMap<String, HueCommand>()
    private var inFlight = 0
    private var cooling = false
    private var groupCooling = false
    private var backingOff = false
    private var backoffJob: Job? = null

    val pendingCount: Int get() = pending.size

    /** True when nothing is waiting to be sent and no request is still waiting for its answer. */
    val isIdle: Boolean get() = pending.isEmpty() && inFlight == 0

    fun submit(command: HueCommand) {
        val waiting = pending[command.key]
        // Writing to a key that is already present keeps its position in a LinkedHashMap.
        pending[command.key] = waiting?.mergedWith(command) ?: command
        pump()
    }

    /** Drops everything that has not been sent yet. Requests already on their way are left to finish. */
    fun clear() {
        pending.clear()
    }

    /**
     * Drops the waiting commands with these [keys] ([HueCommand.key]) and no others. It is how a show that
     * starts or stops in one place leaves the commands of the other places in line (spec/rooms.md).
     */
    fun drop(keys: Collection<String>) {
        for (key in keys) pending.remove(key)
    }

    private fun pump() {
        if (cooling || backingOff || inFlight >= maxInFlight) return
        val key = pending.entries.firstOrNull { !(it.value.isGroup && groupCooling) }?.key ?: return
        val command = pending.remove(key) ?: return

        cooling = true
        scope.launch {
            delay(intervalMs)
            cooling = false
            pump()
        }
        if (command.isGroup) {
            groupCooling = true
            scope.launch {
                delay(groupIntervalMs)
                groupCooling = false
                pump()
            }
        }

        inFlight += 1
        scope.launch {
            try {
                send(command)
                onSuccess(command)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e is HueException.RateLimited) backOff()
                onFailure(command, e)
            } finally {
                inFlight -= 1
                pump()
            }
        }
    }

    private fun backOff() {
        backingOff = true
        backoffJob?.cancel()
        backoffJob = scope.launch {
            delay(backoffMs)
            backingOff = false
            pump()
        }
    }
}
