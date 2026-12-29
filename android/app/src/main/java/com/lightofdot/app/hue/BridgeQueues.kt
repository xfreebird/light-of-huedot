package com.lightofdot.app.hue

import kotlinx.coroutines.CoroutineScope

/**
 * The queues of commands of the paired bridges: one queue each, with the limits a bridge has
 * ([CommandQueue]). The bridges share no budget, so two bridges carry twice the commands, and each is judged
 * by itself: [limit] commands in a row that fail on a bridge mean that this bridge cannot be reached, whatever
 * the others do (spec/bridges.md, section 3).
 *
 * Everything happens on [scope]'s dispatcher, which must be single-threaded, as for a [CommandQueue].
 */
class BridgeQueues(
    private val scope: CoroutineScope,
    /** A command reached its bridge. */
    private val onSent: (bridgeId: String, command: HueCommand) -> Unit = { _, _ -> },
    /** A command did not reach its bridge. */
    private val onFailed: (bridgeId: String, command: HueCommand, error: Throwable) -> Unit = { _, _, _ -> },
    /** A bridge failed [limit] times in a row: it cannot be reached. */
    private val onOutOfReach: (bridgeId: String) -> Unit = {},
    limit: Int = 8,
) {
    private val queues = LinkedHashMap<String, CommandQueue>()

    /** Queues of bridges that are gone, which still send what they hold: lights on their way back. */
    private val closing = ArrayList<CommandQueue>()
    private val failures = FailureCount(limit)

    /**
     * Opens the queue of a bridge, whose commands go out through [send]. A queue the bridge had before is
     * emptied and replaced, and the bridge starts with a clean sheet.
     */
    fun open(bridgeId: String, send: suspend (HueCommand) -> Unit) {
        queues[bridgeId]?.clear()
        failures.forget(bridgeId)
        lateinit var queue: CommandQueue
        queue = CommandQueue(
            scope = scope,
            send = send,
            onFailure = { command, error ->
                onFailed(bridgeId, command, error)
                // A queue that was replaced or closed no longer says how its bridge is doing.
                if (queues[bridgeId] === queue && failures.failed(bridgeId)) onOutOfReach(bridgeId)
            },
            onSuccess = { command ->
                if (queues[bridgeId] === queue) failures.succeeded(bridgeId)
                onSent(bridgeId, command)
            },
        )
        queues[bridgeId] = queue
    }

    /** Whether the bridge has a queue. */
    fun isOpen(bridgeId: String): Boolean = bridgeId in queues

    fun submit(bridgeId: String, command: HueCommand) {
        queues[bridgeId]?.submit(command)
    }

    /**
     * Hands a command to the queue of a bridge and waits until it has gone out ([CommandQueue.deliver]).
     * Returns false when it never did: the bridge has no queue, or the command was taken out of it.
     */
    suspend fun deliver(bridgeId: String, command: HueCommand): Boolean = queues[bridgeId]?.deliver(command) ?: false

    /** Waits until no command with one of these keys is on its way to a bridge any more ([CommandQueue.landed]). */
    suspend fun landed(bridgeId: String, keys: Collection<String>) {
        queues[bridgeId]?.landed(keys)
    }

    /** Takes the waiting commands with these keys out of the queue of one bridge, and of that one only. */
    fun drop(bridgeId: String, keys: Collection<String>) {
        queues[bridgeId]?.drop(keys)
    }

    /** A show is about to start on the bridge: what failed before does not count against it. */
    fun startAfresh(bridgeId: String) {
        failures.forget(bridgeId)
    }

    /**
     * The bridge is no longer one of this device's. Its queue takes nothing more from the shows, sends what
     * it still holds, which puts the lights back, and is then forgotten. It is returned for the one thing
     * that is still said to a bridge that is disconnected: the app's scenes on it are deleted
     * (spec/on-the-bridge.md, section 2).
     */
    fun close(bridgeId: String): CommandQueue? {
        val queue = queues.remove(bridgeId)
        queue?.let { closing += it }
        failures.forget(bridgeId)
        return queue
    }

    /** True when no bridge has anything waiting to be sent or waiting for its answer. */
    val isIdle: Boolean
        get() {
            closing.removeAll { it.isIdle }
            return closing.isEmpty() && queues.values.all { it.isIdle }
        }
}
