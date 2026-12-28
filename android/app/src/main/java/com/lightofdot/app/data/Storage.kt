package com.lightofdot.app.data

import android.content.Context
import android.content.SharedPreferences
import com.lightofdot.app.core.Appearance
import com.lightofdot.app.hue.PairedBridge
import com.lightofdot.app.hue.PlaceKey
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.playback.ShowSoundInfo
import com.lightofdot.app.shows.CommunitySound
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
 * [device] holds what belongs to this device and its network: which bridges it is paired with, where shows
 * run, demo mode, and what has been asked or played here. It is never backed up. Neither are the bridges'
 * keys, which live in [SecretStore].
 */
class Storage(private val kept: SharedPreferences, private val device: SharedPreferences) {

    constructor(context: Context) : this(
        kept = context.applicationContext.getSharedPreferences(KEPT_FILE, Context.MODE_PRIVATE),
        device = context.applicationContext.getSharedPreferences(DEVICE_FILE, Context.MODE_PRIVATE),
    )

    init {
        moveKeptValuesToTheirFile()
        listTheOneBridge()
    }

    /** The bridges this device is paired with, in the order they were paired (spec/bridges.md, section 1). */
    fun loadBridges(): List<PairedBridge> = bridgeIds().mapNotNull { id ->
        val host = device.getString(bridgeValue(id, HOST), null) ?: return@mapNotNull null
        val fingerprint = device.getString(bridgeValue(id, FINGERPRINT), null) ?: return@mapNotNull null
        PairedBridge(
            id = id,
            host = host,
            name = device.getString(bridgeValue(id, NAME), null) ?: L10n.hueBridge,
            fingerprint = fingerprint,
        )
    }

    /** Keeps the bridges as they are now, in this order, and forgets what was kept about any other. */
    fun saveBridges(bridges: List<PairedBridge>) {
        val edit = device.edit()
        for (gone in bridgeIds() - bridges.map { it.id }.toSet()) {
            edit.remove(bridgeValue(gone, HOST)).remove(bridgeValue(gone, NAME)).remove(bridgeValue(gone, FINGERPRINT))
                .remove(bridgeValue(gone, COULD_NOT_CARRY))
        }
        for (bridge in bridges) {
            edit.putString(bridgeValue(bridge.id, HOST), bridge.host)
                .putString(bridgeValue(bridge.id, NAME), bridge.name)
                .putString(bridgeValue(bridge.id, FINGERPRINT), bridge.fingerprint)
        }
        edit.putString(BRIDGES, bridges.joinToString(SEPARATOR) { it.id }).apply()
    }

    private fun bridgeIds(): List<String> =
        device.getString(BRIDGES, null)?.split(SEPARATOR)?.filter { it.isNotEmpty() }?.distinct() ?: emptyList()

    /**
     * The bridge this device was paired with while the app knew one bridge only, or null when it never was.
     * What was kept then without naming a bridge, a place or the bridge's key, belongs to this one.
     */
    val formerBridgeId: String?
        get() = device.getString(FORMER_BRIDGE, null)

    /** The current place, as its key: the bridge's id with the place's id on that bridge. */
    var currentPlace: String?
        get() = device.getString(CURRENT_PLACE, null)
        set(value) {
            device.edit().putString(CURRENT_PLACE, value).apply()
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

    /**
     * "Shows go on without the app" (spec/on-the-bridge.md, section 6): when the app cannot keep playing, the
     * bridge carries the show on. On unless the person switched it off.
     */
    var showsGoOn: Boolean
        get() = kept.getBoolean(SHOWS_GO_ON, true)
        set(value) {
            kept.edit().putBoolean(SHOWS_GO_ON, value).apply()
        }

    /**
     * Whether a bridge could not take a show the last time one was to go on there: it refused the app's
     * scene or its recall, or did not answer. Settings says so until the bridge takes one.
     */
    fun couldNotCarry(bridgeId: String): Boolean = device.getBoolean(bridgeValue(bridgeId, COULD_NOT_CARRY), false)

    fun setCouldNotCarry(bridgeId: String, value: Boolean) {
        if (value == couldNotCarry(bridgeId)) return
        val edit = device.edit()
        if (value) edit.putBoolean(bridgeValue(bridgeId, COULD_NOT_CARRY), true) else edit.remove(bridgeValue(bridgeId, COULD_NOT_CARRY))
        edit.apply()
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

    /**
     * How loud the sound plays that a built-in show came with (spec/show-sound.md, section 5). It is kept
     * where a picked file's volume is, without a name beside it.
     */
    fun loadCameWithAppVolume(showId: String): Double =
        kept.getFloat(SOUND_VOLUME + showId, ShowSoundInfo.DEFAULT_VOLUME.toFloat()).toDouble()
            .coerceIn(ShowSoundInfo.MIN_VOLUME, ShowSoundInfo.MAX_VOLUME)

    fun saveCameWithAppVolume(showId: String, volume: Double) {
        kept.edit().putFloat(SOUND_VOLUME + showId, volume.toFloat()).apply()
    }

    /** Whether the sound of a built-in show is switched off. Whatever sound the show has stays as it is. */
    fun soundOff(showId: String): Boolean = kept.getBoolean(SOUND_OFF + showId, false)

    fun setSoundOff(showId: String, off: Boolean) {
        val edit = kept.edit()
        if (off) edit.putBoolean(SOUND_OFF + showId, true) else edit.remove(SOUND_OFF + showId)
        edit.apply()
    }

    /**
     * "Play sounds with shows", in Settings: off, no show makes a sound on this device. It belongs to the
     * device and is in no backup.
     */
    var playSounds: Boolean
        get() = device.getBoolean(PLAY_SOUNDS, true)
        set(value) {
            device.edit().putBoolean(PLAY_SOUNDS, value).apply()
        }

    /**
     * The sounds of community shows that were asked for and are not there yet (spec/community-sound.md,
     * section 4): the show's id with what its link said about the file. One stays until its sound has
     * arrived or the person chose to leave it. It is kept on the device only.
     */
    fun loadAwaitedSounds(): Map<String, CommunitySound> {
        val awaited = LinkedHashMap<String, CommunitySound>()
        for ((key, value) in device.all) {
            if (!key.startsWith(AWAITED_SOUND) || value !is String) continue
            val parts = value.split(SEPARATOR)
            if (parts.size != 3) continue
            CommunitySound.of(parts[0], parts[1], parts[2])?.let { awaited[key.removePrefix(AWAITED_SOUND)] = it }
        }
        return awaited
    }

    fun saveAwaitedSound(showId: String, sound: CommunitySound) {
        device.edit().putString(AWAITED_SOUND + showId, listOf(sound.file, sound.size, sound.sum).joinToString(SEPARATOR)).apply()
    }

    fun removeAwaitedSound(showId: String) {
        if (device.contains(AWAITED_SOUND + showId)) device.edit().remove(AWAITED_SOUND + showId).apply()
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

    /**
     * Earlier versions knew one bridge, kept under names of its own. It becomes the first of the list, and
     * the place that was chosen on it stays the current place, so nobody pairs or chooses again because of
     * the update (spec/bridges.md, section 1). The bridge's key is moved by [BridgeKeys].
     */
    private fun listTheOneBridge() {
        val id = device.getString(ONE_ID, null) ?: return
        val edit = device.edit()
        val host = device.getString(ONE_HOST, null)
        val fingerprint = device.getString(ONE_FINGERPRINT, null)
        // A list that is already there was written by this version: the old values are only left over.
        if (!device.contains(BRIDGES) && host != null && fingerprint != null) {
            edit.putString(BRIDGES, id)
                .putString(bridgeValue(id, HOST), host)
                .putString(bridgeValue(id, FINGERPRINT), fingerprint)
                .putString(FORMER_BRIDGE, id)
            device.getString(ONE_NAME, null)?.let { edit.putString(bridgeValue(id, NAME), it) }
            // A place kept without a bridge is that place on this bridge.
            device.getString(ONE_PLACE, null)?.let { edit.putString(CURRENT_PLACE, PlaceKey.of(id, it)) }
        }
        // Only once the list is safely written do the old values go.
        if (!edit.commit()) return
        device.edit()
            .remove(ONE_ID).remove(ONE_HOST).remove(ONE_NAME).remove(ONE_FINGERPRINT).remove(ONE_PLACE)
            .apply()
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
        private const val SHOWS_GO_ON = SETTINGS + "showsGoOn"
        private const val TUNING = "tuning."
        private const val SPEED = TUNING + "speed."
        private const val BRIGHTNESS = TUNING + "brightness."
        private const val SOUND_NAME = TUNING + "soundName."
        private const val SOUND_VOLUME = TUNING + "soundVolume."
        private const val SOUND_OFF = TUNING + "soundOff."
        private const val PLAY_SOUNDS = "sounds.play"
        private const val AWAITED_SOUND = "sounds.awaited."

        private const val BRIDGES = "bridges"
        private const val FORMER_BRIDGE = "bridges.former"
        private const val HOST = "host"
        private const val NAME = "name"
        private const val FINGERPRINT = "fingerprint"
        private const val COULD_NOT_CARRY = "couldNotCarry"
        private const val CURRENT_PLACE = "target.place"

        /** What is kept about one bridge of the list: `bridges.<id>.host` and so on. */
        private fun bridgeValue(bridgeId: String, what: String): String = "$BRIDGES.$bridgeId.$what"

        // The names the one bridge of earlier versions was kept under.
        private const val ONE_ID = "bridge.id"
        private const val ONE_HOST = "bridge.host"
        private const val ONE_NAME = "bridge.name"
        private const val ONE_FINGERPRINT = "bridge.fingerprint"
        private const val ONE_PLACE = "target.group"
        private const val DEMO = "demo"
        private const val ASKED_TO_NOTIFY = "asked.notifications"
        private const val RECENT_SHOWS = "recentShows"
        private const val SEPARATOR = "\n"

        private fun isKept(key: String): Boolean =
            key == CUSTOM_SHOWS || key.startsWith(SETTINGS) || key.startsWith(TUNING)
    }
}
