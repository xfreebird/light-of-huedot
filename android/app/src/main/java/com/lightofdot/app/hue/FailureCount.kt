package com.lightofdot.app.hue

/**
 * Counts, bridge by bridge, the commands that failed in a row. A bridge that fails [limit] times in a row
 * cannot be reached, and the shows of its places stop; what happens on another bridge does not count for or
 * against it (spec/bridges.md, section 3).
 */
class FailureCount(private val limit: Int = 8) {
    private val inARow = HashMap<String, Int>()

    /** A command reached the bridge: its count starts again. */
    fun succeeded(bridgeId: String) {
        inARow.remove(bridgeId)
    }

    /**
     * A command to the bridge failed. Returns true when that was the last one it is given: the bridge counts
     * as out of reach, and its count starts again.
     */
    fun failed(bridgeId: String): Boolean {
        val now = (inARow[bridgeId] ?: 0) + 1
        if (now < limit) {
            inARow[bridgeId] = now
            return false
        }
        inARow.remove(bridgeId)
        return true
    }

    /** The bridge starts with a clean sheet: a show is about to start on it, or it was connected again. */
    fun forget(bridgeId: String) {
        inARow.remove(bridgeId)
    }
}
