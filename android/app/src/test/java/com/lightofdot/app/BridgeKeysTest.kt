package com.lightofdot.app

import com.lightofdot.app.data.BridgeKeys
import com.lightofdot.app.data.Secrets
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The keys of the paired bridges (spec/bridges.md, section 1): one for each bridge, under the bridge's id,
 * and the key of the one bridge of an earlier version moved there without anybody pairing again.
 */
class BridgeKeysTest {

    private val hall = "001788fffe1a2b3c"
    private val garden = "001788fffe4d5e6f"

    /** Secrets held in memory. [full] makes storing fail, as a device does that cannot seal a value. */
    private class FakeSecrets(initial: Map<String, String> = emptyMap()) : Secrets {
        val values = HashMap(initial)
        var full = false

        override fun put(name: String, value: String): Boolean {
            if (full) return false
            values[name] = value
            return true
        }

        override fun get(name: String): String? = values[name]

        override fun remove(name: String) {
            values.remove(name)
        }
    }

    @Test
    fun theKeyOfTheOneBridgeIsMovedUnderItsId() {
        val secrets = FakeSecrets(mapOf("bridge.appKey" to "key-of-the-hall"))
        val keys = BridgeKeys(secrets, formerBridgeId = hall)

        assertEquals("key-of-the-hall", keys.get(hall))

        assertEquals(mapOf("bridge.appKey.$hall" to "key-of-the-hall"), secrets.values)
        // And it is read from there from then on.
        assertEquals("key-of-the-hall", keys.get(hall))
    }

    @Test
    fun theOldCopyOfTheKeyStaysUntilTheNewOneIsWritten() {
        val secrets = FakeSecrets(mapOf("bridge.appKey" to "key-of-the-hall"))
        secrets.full = true
        val keys = BridgeKeys(secrets, formerBridgeId = hall)

        // The device could not store it under the bridge's id: the key is still read, and still there.
        assertEquals("key-of-the-hall", keys.get(hall))
        assertEquals(mapOf("bridge.appKey" to "key-of-the-hall"), secrets.values)

        secrets.full = false
        assertEquals("key-of-the-hall", keys.get(hall))
        assertEquals(mapOf("bridge.appKey.$hall" to "key-of-the-hall"), secrets.values)
    }

    @Test
    fun theKeyFromBeforeBelongsToTheBridgeOfThatTimeAndToNoOther() {
        val secrets = FakeSecrets(mapOf("bridge.appKey" to "key-of-the-hall"))
        val keys = BridgeKeys(secrets, formerBridgeId = hall)

        assertNull(keys.get(garden))
        assertEquals(mapOf("bridge.appKey" to "key-of-the-hall"), secrets.values)
        // Without a bridge from before, a key under the old name is nobody's.
        assertNull(BridgeKeys(secrets, formerBridgeId = null).get(hall))
    }

    @Test
    fun eachBridgeHasItsOwnKeyUnderItsId() {
        val secrets = FakeSecrets()
        val keys = BridgeKeys(secrets, formerBridgeId = null)

        assertTrue(keys.put(hall, "key-of-the-hall"))
        assertTrue(keys.put(garden, "key-of-the-garden"))

        assertEquals("key-of-the-hall", keys.get(hall))
        assertEquals("key-of-the-garden", keys.get(garden))
        assertEquals(setOf("bridge.appKey.$hall", "bridge.appKey.$garden"), secrets.values.keys)
    }

    @Test
    fun disconnectingABridgeRemovesItsKeyAndNoOther() {
        val secrets = FakeSecrets(mapOf("bridge.appKey" to "key-of-the-hall"))
        val keys = BridgeKeys(secrets, formerBridgeId = hall)
        keys.put(garden, "key-of-the-garden")

        // Also the copy under the old name, which was never read here.
        keys.remove(hall)

        assertNull(keys.get(hall))
        assertEquals(mapOf("bridge.appKey.$garden" to "key-of-the-garden"), secrets.values)
    }

    @Test
    fun pairingTheBridgeFromBeforeAgainLeavesNoOldKeyBehind() {
        val secrets = FakeSecrets(mapOf("bridge.appKey" to "old-key"))
        val keys = BridgeKeys(secrets, formerBridgeId = hall)

        assertTrue(keys.put(hall, "new-key"))

        assertEquals("new-key", keys.get(hall))
        assertEquals(mapOf("bridge.appKey.$hall" to "new-key"), secrets.values)
    }

    @Test
    fun aKeyThatCannotBeStoredIsReported() {
        val secrets = FakeSecrets()
        secrets.full = true

        assertFalse(BridgeKeys(secrets, formerBridgeId = null).put(hall, "key"))
        assertNull(BridgeKeys(secrets, formerBridgeId = null).get(hall))
    }
}
