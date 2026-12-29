package com.lightofdot.app.hue

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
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
 * A request about a scene takes its turn here as a group command (spec/on-the-bridge.md, section 2). Whoever
 * needs to know that it has gone out hands it over with [deliver] and waits for the answer.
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

    /** Who waits to hear what became of a waiting command, by the command's key. */
    private val awaited = HashMap<String, ArrayList<CompletableDeferred<Boolean>>>()
    private var inFlight = 0

    /** The keys of the commands that are on their way to the bridge, and who waits for them to have arrived. */
    private val flying = HashMap<String, Int>()
    private val landings = ArrayList<Pair<Set<String>, CompletableDeferred<Unit>>>()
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

    /**
     * Hands [command] over like [submit] and waits until it has gone out. Returns false when it was taken out
     * of the queue before that, and throws what went wrong when the bridge refused it or did not answer.
     */
    suspend fun deliver(command: HueCommand): Boolean {
        val done = CompletableDeferred<Boolean>()
        awaited.getOrPut(command.key) { ArrayList() } += done
        submit(command)
        return done.await()
    }

    /**
     * Waits until no command with one of these [keys] is on its way to the bridge any more. Commands that
     * still wait in the queue do not count. It is for a request that must come after them at the bridge, and
     * not only leave after them: the one that hands a place over (spec/on-the-bridge.md).
     */
    suspend fun landed(keys: Collection<String>) {
        val wanted = keys.toSet()
        if (wanted.none { it in flying }) return
        val done = CompletableDeferred<Unit>()
        landings += wanted to done
        done.await()
    }

    /** Drops everything that has not been sent yet. Requests already on their way are left to finish. */
    fun clear() {
        pending.clear()
        val waiting = awaited.values.flatten()
        awaited.clear()
        for (done in waiting) done.complete(false)
    }

    /**
     * Drops the waiting commands with these [keys] ([HueCommand.key]) and no others. It is how a show that
     * starts or stops in one place leaves the commands of the other places in line (spec/rooms.md).
     */
    fun drop(keys: Collection<String>) {
        for (key in keys) {
            if (pending.remove(key) == null) continue
            awaited.remove(key)?.forEach { it.complete(false) }
        }
    }

    private fun pump() {
        if (cooling || backingOff || inFlight >= maxInFlight) return
        val key = pending.entries.firstOrNull { !(it.value.isGroup && groupCooling) }?.key ?: return
        val command = pending.remove(key) ?: return
        val waiting = awaited.remove(key)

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
        flying[key] = (flying[key] ?: 0) + 1
        scope.launch {
            try {
                send(command)
                onSuccess(command)
                waiting?.forEach { it.complete(true) }
            } catch (e: CancellationException) {
                waiting?.forEach { it.complete(false) }
                throw e
            } catch (e: Exception) {
                if (e is HueException.RateLimited) backOff()
                onFailure(command, e)
                waiting?.forEach { it.completeExceptionally(e) }
            } finally {
                inFlight -= 1
                val left = (flying[key] ?: 1) - 1
                if (left > 0) flying[key] = left else flying.remove(key)
                landings.removeAll { (keys, done) -> keys.none { it in flying } && done.complete(Unit) }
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
