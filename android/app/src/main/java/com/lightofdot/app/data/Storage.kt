package com.lightofdot.app.data

import android.content.Context
import android.content.SharedPreferences
import com.lightofdot.app.core.Appearance
import com.lightofdot.app.hue.PairedBridge
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.playback.ShowSoundInfo
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.CustomShowJson
import com.lightofdot.app.shows.ShowTuning

/**
 * Everything the app remembers that is not secret, in two files.
 *
 * [kept] holds what belongs to the person: the shows they made, how each show is tuned (its speed, its
 * brightness, and the name and volume of its sound), and the settings. It is the one file the device's
 * backup takes (`res/xml/data_extraction_rules.xml` and `backup_rules.xml` name it), so it comes back after
 * a restore and moves to a new phone.
 *
 * [device] holds what belongs to this device and its network: which bridge it is paired with, where shows
 * run, demo mode, and what has been asked or played here. It is never backed up. Neither is the bridge key,
 * which lives in [SecretStore].
 */
class Storage(private val kept: SharedPreferences, private val device: SharedPreferences) {

    constructor(context: Context) : this(
        kept = context.applicationContext.getSharedPreferences(KEPT_FILE, Context.MODE_PRIVATE),
        device = context.applicationContext.getSharedPreferences(DEVICE_FILE, Context.MODE_PRIVATE),
    )

    init {
        moveKeptValuesToTheirFile()
    }

    fun loadBridge(): PairedBridge? {
        val id = device.getString(BRIDGE_ID, null) ?: return null
        val host = device.getString(BRIDGE_HOST, null) ?: return null
        val fingerprint = device.getString(BRIDGE_FINGERPRINT, null) ?: return null
        return PairedBridge(
            id = id,
            host = host,
            name = device.getString(BRIDGE_NAME, null) ?: L10n.hueBridge,
            fingerprint = fingerprint,
        )
    }

    fun saveBridge(bridge: PairedBridge) {
        device.edit()
            .putString(BRIDGE_ID, bridge.id)
            .putString(BRIDGE_HOST, bridge.host)
            .putString(BRIDGE_NAME, bridge.name)
            .putString(BRIDGE_FINGERPRINT, bridge.fingerprint)
            .apply()
    }

    fun clearBridge() {
        device.edit()
            .remove(BRIDGE_ID)
            .remove(BRIDGE_HOST)
            .remove(BRIDGE_NAME)
            .remove(BRIDGE_FINGERPRINT)
            .remove(SELECTED_GROUP)
            .apply()
    }

    var selectedGroupId: String?
        get() = device.getString(SELECTED_GROUP, null)
        set(value) {
            device.edit().putString(SELECTED_GROUP, value).apply()
        }

    var demo: Boolean
        get() = device.getBoolean(DEMO, false)
        set(value) {
            device.edit().putBoolean(DEMO, value).apply()
        }

    var restoreOnStop: Boolean
        get() = kept.getBoolean(RESTORE_ON_STOP, true)
        set(value) {
            kept.edit().putBoolean(RESTORE_ON_STOP, value).apply()
        }

    var keepAwake: Boolean
        get() = kept.getBoolean(KEEP_AWAKE, true)
        set(value) {
            kept.edit().putBoolean(KEEP_AWAKE, value).apply()
        }

    /** Light, dark, or as the device is. Kept as the plain word. */
    var appearance: Appearance
        get() = Appearance.fromKey(kept.getString(APPEARANCE, null))
        set(value) {
            kept.edit().putString(APPEARANCE, value.key).apply()
        }

    /** True once the user has been asked whether the app may show notifications; it asks only once. */
    var askedToNotify: Boolean
        get() = device.getBoolean(ASKED_TO_NOTIFY, false)
        set(value) {
            device.edit().putBoolean(ASKED_TO_NOTIFY, value).apply()
        }

    /** The ids of the shows played most recently, newest first: the ones offered under the app's icon. */
    var recentShowIds: List<String>
        get() = device.getString(RECENT_SHOWS, null)?.split(SEPARATOR)?.filter { it.isNotEmpty() } ?: emptyList()
        set(value) {
            device.edit().putString(RECENT_SHOWS, value.joinToString(SEPARATOR)).apply()
        }

    fun loadTuning(showId: String): ShowTuning? {
        if (!kept.contains(SPEED + showId) && !kept.contains(BRIGHTNESS + showId)) return null
        return ShowTuning(
            speed = kept.getFloat(SPEED + showId, ShowTuning.DEFAULT_SPEED.toFloat()).toDouble()
                .coerceIn(ShowTuning.MIN_SPEED, ShowTuning.MAX_SPEED),
            brightness = kept.getFloat(BRIGHTNESS + showId, ShowTuning.DEFAULT_BRIGHTNESS.toFloat()).toDouble()
                .coerceIn(ShowTuning.MIN_BRIGHTNESS, ShowTuning.MAX_BRIGHTNESS),
        )
    }

    fun saveTuning(showId: String, tuning: ShowTuning) {
        kept.edit()
            .putFloat(SPEED + showId, tuning.speed.toFloat())
            .putFloat(BRIGHTNESS + showId, tuning.brightness.toFloat())
            .apply()
    }

    fun removeTuning(showId: String) {
        kept.edit().remove(SPEED + showId).remove(BRIGHTNESS + showId).apply()
    }

    /**
     * What a show keeps about its sound, next to its speed and brightness: the name its file had and how
     * loud it plays. The file itself is not here and not in any backup ([SoundFiles]), so after a restore
     * the show still says which sound it had, and that it is missing.
     */
    fun loadSound(showId: String): ShowSoundInfo? {
        val name = kept.getString(SOUND_NAME + showId, null) ?: return null
        return ShowSoundInfo(
            name = name,
            volume = kept.getFloat(SOUND_VOLUME + showId, ShowSoundInfo.DEFAULT_VOLUME.toFloat()).toDouble()
                .coerceIn(ShowSoundInfo.MIN_VOLUME, ShowSoundInfo.MAX_VOLUME),
        )
    }

    fun saveSound(showId: String, sound: ShowSoundInfo) {
        kept.edit()
            .putString(SOUND_NAME + showId, sound.name)
            .putFloat(SOUND_VOLUME + showId, sound.volume.toFloat())
            .apply()
    }

    fun removeSound(showId: String) {
        kept.edit().remove(SOUND_NAME + showId).remove(SOUND_VOLUME + showId).apply()
    }

    /** The shows made in the editor, oldest first. */
    fun loadCustomShows(): List<CustomShow> = CustomShowJson.decode(kept.getString(CUSTOM_SHOWS, null))

    fun saveCustomShows(shows: List<CustomShow>) {
        kept.edit().putString(CUSTOM_SHOWS, CustomShowJson.encode(shows)).apply()
    }

    /**
     * Earlier versions kept everything in the device's file. What belongs in [kept] is moved there once,
     * so the backup, which takes that file whole, never carries anything about the bridge.
     */
    private fun moveKeptValuesToTheirFile() {
        val old = device.all.filterKeys { isKept(it) }
        if (old.isEmpty()) return
        val into = kept.edit()
        for ((key, value) in old) {
            // What is already there is newer: it was written by this version, or came back from a backup.
            if (kept.contains(key)) continue
            when (value) {
                is String -> into.putString(key, value)
                is Boolean -> into.putBoolean(key, value)
                is Float -> into.putFloat(key, value)
                is Int -> into.putInt(key, value)
                is Long -> into.putLong(key, value)
            }
        }
        // Only once they are safely written are the old copies removed.
        if (!into.commit()) return
        val from = device.edit()
        for (key in old.keys) from.remove(key)
        from.apply()
    }

    companion object {
        /** The file the backup takes. The backup rules in `res/xml` name it; a test keeps the two in step. */
        const val KEPT_FILE = "light_of_dot_shows_and_settings"

        /** The file that stays on this device. */
        const val DEVICE_FILE = "light_of_dot"

        private const val CUSTOM_SHOWS = "customShows"
        private const val SETTINGS = "settings."
        private const val RESTORE_ON_STOP = SETTINGS + "restoreOnStop"
        private const val KEEP_AWAKE = SETTINGS + "keepAwake"
        private const val APPEARANCE = SETTINGS + "appearance"
        private const val TUNING = "tuning."
        private const val SPEED = TUNING + "speed."
        private const val BRIGHTNESS = TUNING + "brightness."
        private const val SOUND_NAME = TUNING + "soundName."
        private const val SOUND_VOLUME = TUNING + "soundVolume."

        private const val BRIDGE_ID = "bridge.id"
        private const val BRIDGE_HOST = "bridge.host"
        private const val BRIDGE_NAME = "bridge.name"
        private const val BRIDGE_FINGERPRINT = "bridge.fingerprint"
        private const val SELECTED_GROUP = "target.group"
        private const val DEMO = "demo"
        private const val ASKED_TO_NOTIFY = "asked.notifications"
        private const val RECENT_SHOWS = "recentShows"
        private const val SEPARATOR = "\n"

        private fun isKept(key: String): Boolean =
            key == CUSTOM_SHOWS || key.startsWith(SETTINGS) || key.startsWith(TUNING)
    }
}
