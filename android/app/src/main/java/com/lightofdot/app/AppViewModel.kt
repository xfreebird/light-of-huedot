package com.lightofdot.app

import android.Manifest
import android.app.Application
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.lightofdot.app.assistant.ShowShortcuts
import com.lightofdot.app.core.Appearance
import com.lightofdot.app.data.SecretStore
import com.lightofdot.app.data.SoundFiles
import com.lightofdot.app.data.StartState
import com.lightofdot.app.data.Storage
import com.lightofdot.app.hue.BridgeTrust
import com.lightofdot.app.hue.CommandQueue
import com.lightofdot.app.hue.DiscoveredBridge
import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HttpsTransport
import com.lightofdot.app.hue.HueApi
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueDiscovery
import com.lightofdot.app.hue.HueException
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.hue.PairedBridge
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.playback.DemoPlaces
import com.lightofdot.app.playback.LivePlayer
import com.lightofdot.app.playback.NotificationContent
import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.playback.PlaceInfo
import com.lightofdot.app.playback.PlaceSession
import com.lightofdot.app.playback.PlayOutcome
import com.lightofdot.app.playback.PlayRequest
import com.lightofdot.app.playback.PlayingPlaces
import com.lightofdot.app.playback.PlayingStatus
import com.lightofdot.app.playback.ShowNotification
import com.lightofdot.app.playback.ShowRemote
import com.lightofdot.app.playback.ShowService
import com.lightofdot.app.playback.ShowSound
import com.lightofdot.app.playback.ShowSoundInfo
import com.lightofdot.app.playback.SoundCue
import com.lightofdot.app.playback.SoundRules
import com.lightofdot.app.playback.SoundState
import com.lightofdot.app.playback.SoundStatus
import com.lightofdot.app.playback.named
import com.lightofdot.app.playback.showMayRun
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.ShareLink
import com.lightofdot.app.shows.SharedShow
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowTuning
import com.lightofdot.app.sound.Microphone
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.firstOrNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.io.IOException
import java.util.UUID

/** Whether the app still needs a bridge (or demo mode), or is ready to play shows. */
enum class Phase { CONNECT, READY }

/** Screens stacked on top of the root screen of the current [Phase]. */
sealed interface Screen {
    data object Pairing : Screen
    data object Settings : Screen
    data class Show(val showId: String) : Screen

    /** The editor for a show the user makes; [showId] is null while the show is new and not yet saved. */
    data class Editor(val showId: String?) : Screen
}

sealed interface PairState {
    data object Idle : PairState

    /** Waiting for the bridge's button. [note] carries a passing problem, such as the bridge not answering. */
    data class Waiting(val secondsLeft: Int, val note: String? = null) : PairState
    data object TimedOut : PairState
    data class Failed(val message: String) : PairState
}

/**
 * The app's state and everything that changes it. Screens read the properties and call the functions; all of
 * it runs on the main thread, with network calls suspended onto a background dispatcher further down.
 *
 * It also owns the shows that are playing, one for each place at most ([PlayingPlaces]), and the sound of the
 * one that has one ([ShowSound]). The notification, the launcher shortcuts and assistants reach them through
 * [ShowRemote], where this view model attaches itself as the [LivePlayer].
 */
class AppViewModel(application: Application) : AndroidViewModel(application), LivePlayer {

    private val app: Application get() = getApplication()
    private val storage = Storage(application)
    private val secrets = SecretStore(application)
    private val discovery = HueDiscovery(application)
    private val microphone = Microphone(application)
    private val soundFiles = SoundFiles(application)

    var phase by mutableStateOf(Phase.CONNECT)
        private set
    var demo by mutableStateOf(false)
        private set
    var bridge by mutableStateOf<PairedBridge?>(null)
        private set
    var lights by mutableStateOf<List<HueLight>>(emptyList())
        private set
    var groups by mutableStateOf<List<HueGroup>>(emptyList())
        private set
    var selectedGroupId by mutableStateOf<String?>(null)
        private set
    var refreshing by mutableStateOf(false)
        private set

    /** A problem with the bridge worth showing on the home screen, or null. */
    var errorMessage by mutableStateOf<String?>(null)
        private set

    /** The bridge has stopped accepting this app (or is no longer the paired one): only pairing again helps. */
    var needsPairing by mutableStateOf(false)
        private set

    val discovered = mutableStateListOf<DiscoveredBridge>()
    var scanning by mutableStateOf(false)
        private set
    var pairTarget by mutableStateOf<DiscoveredBridge?>(null)
        private set
    var pairState by mutableStateOf<PairState>(PairState.Idle)
        private set

    /** The places that are playing, each with its show, in the order the shows were started. */
    val sessions = mutableStateListOf<PlaceSession>()

    /** A show is waiting for the bridge to say how its lights are, before it starts. */
    var starting by mutableStateOf(false)
        private set

    /** What each show keeps about its sound: the name its file had, and its volume. */
    val sounds = mutableStateMapOf<String, ShowSoundInfo>()

    /** The shows whose sound cannot be played, because the copy is gone or damaged. They play silently. */
    var missingSounds by mutableStateOf<Set<String>>(emptySet())
        private set

    /** How the sound that is heard is doing. */
    var soundState by mutableStateOf(SoundState())
        private set

    /** A file that was picked is being copied and tried out. */
    var addingSound by mutableStateOf(false)
        private set

    /** Live Sound was asked to play but may not use the microphone; its screen says so until that changes. */
    var microphoneBlocked by mutableStateOf(false)
        private set

    /**
     * Whether the app may show its notification. While it may, a show carries on behind other apps; while it
     * may not, a show waits there, and Settings says so.
     */
    var canNotify by mutableStateOf(true)
        private set

    /** A show a launcher shortcut or an assistant asked to play. Its screen starts it, as Play would. */
    var playRequest by mutableStateOf<PlayRequest?>(null)
        private set

    var restoreOnStop by mutableStateOf(true)
        private set
    var keepAwake by mutableStateOf(true)
        private set

    /** Light, dark, or as the device is. */
    var appearance by mutableStateOf(Appearance.SYSTEM)
        private set

    val tunings = mutableStateMapOf<String, ShowTuning>()
    val stack = mutableStateListOf<Screen>()

    /** The shows the user made in the editor, oldest first. */
    val customShows = mutableStateListOf<CustomShow>()

    /** The show open in the editor with the user's unsaved changes, or null when the editor is closed. */
    var editorDraft by mutableStateOf<CustomShow?>(null)
        private set

    /** True while the editor holds a show that has never been saved. */
    var editorIsNew by mutableStateOf(false)
        private set
    private var editorOriginal: CustomShow? = null

    /**
     * A show that arrived in a link and waits for the user's answer: add it, or not. It is shown, never
     * played, and nothing is kept until the user says so.
     */
    var incomingShow by mutableStateOf<SharedShow?>(null)
        private set

    /** One plain message to show once, such as that a link could not be read. */
    var notice by mutableStateOf<String?>(null)
        private set

    private var appKey: String? = null
    private var api: HueApi? = null
    private var queue: CommandQueue? = null
    private var failureStreak = 0

    /** The demo place the screens act on while the app is in demo mode. */
    private var demoPlaceId by mutableStateOf(DemoPlaces.ROOM_ID)

    /**
     * The shows that are playing and the lights they drive. It tells [onPlayingChanged] whenever the list of
     * playing places has changed.
     */
    private val playingPlaces = PlayingPlaces(
        scope = viewModelScope,
        submit = { command -> queue?.submit(command) },
        drop = { keys -> queue?.drop(keys) },
        onChange = { onPlayingChanged() },
    )

    /** The player of the one sound that is heard. Its controls on the lock screen act on the show it belongs to. */
    private val sound = ShowSound(
        application,
        object : ShowSound.Controls {
            override fun pause() = pauseSoundingShow()
            override fun carryOn() = carryOnSoundingShow()
            override fun stopAll() {
                this@AppViewModel.stopAll()
            }
        },
    )

    /** The sound the player was last told to play. */
    private var cue: SoundCue? = null

    /** Counts the sounds added to each show, so that a show's new sound is not taken for the one before. */
    private val soundVersions = HashMap<String, Int>()
    private var scanJob: Job? = null
    private var pairJob: Job? = null
    private var startJob: Job? = null
    private var inBackground = false

    /**
     * Commands go to the bridge on this scope, which outlives [viewModelScope] by a moment: when the app's
     * last screen closes, the commands that put the lights back still have to go out.
     */
    private val sendScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** The wait for the last batch of commands to go out, and a count that tells the latest wait from older ones. */
    private var lastDrain: Job? = null
    private var drainTurn = 0

    /** The user swiped the notification of what is playing away; it stays away until the next show starts. */
    private var notificationDismissed = false

    init {
        ShowRemote.attach(this)
        canNotify = ShowNotification.canShow(application)
        restoreOnStop = storage.restoreOnStop
        keepAwake = storage.keepAwake
        appearance = storage.appearance
        // The system keeps its own note of the choice, and loses it when the app's data is restored.
        SystemAppearance.tell(application, appearance)
        customShows.addAll(storage.loadCustomShows())
        for (id in ShowCatalog.all.map { it.id } + customShows.map { it.id }) {
            storage.loadTuning(id)?.let { tunings[id] = it }
            storage.loadSound(id)?.let { sounds[id] = it }
        }
        soundFiles.clearLeftovers()
        refreshMissingSounds()
        // Posted, not at once: what the player reports must not come back into what the view model is doing.
        viewModelScope.launch(Dispatchers.Main) {
            sound.state.collect { state ->
                soundState = state
                refreshMissingSounds()
                if (sessions.isNotEmpty()) settle()
            }
        }
        val saved = storage.loadBridge()
        when (val start = StartState.from(storage.demo, saved, if (saved != null) secrets.get(APP_KEY) else null)) {
            StartState.Demo -> {
                demo = true
                phase = Phase.READY
            }
            is StartState.Ready -> {
                bridge = start.bridge
                appKey = start.key
                selectedGroupId = storage.selectedGroupId
                openSession(start.bridge, start.key)
                phase = Phase.READY
                refresh()
            }
            // Also where a restored backup lands: the shows and settings are there, the bridge key is not.
            StartState.Connect -> {
                phase = Phase.CONNECT
                startScan()
            }
        }
    }

    // region Places

    /** Where a show can play: the bridge's rooms, zones and home, or the three places of demo mode. */
    val allPlaces: List<HueGroup>
        get() = if (demo) DemoPlaces.all else groups

    /**
     * The current place: the one chosen in the place picker, which is the one the screens act on. Play starts
     * a show there. Choosing another place never stops anything.
     */
    val currentPlace: HueGroup?
        get() {
            if (demo) return DemoPlaces.all.let { all -> all.firstOrNull { it.id == demoPlaceId } ?: all.first() }
            return groups.firstOrNull { it.id == selectedGroupId } ?: defaultGroup(groups)
        }

    /** The lights of a place a show would run on, in dot order. */
    private fun lightsOf(place: HueGroup): List<HueLight> {
        val byId = lights.associateBy { it.id }
        return place.lightIds.mapNotNull { byId[it] }
    }

    /** How many dots a show has in [place]: its lights, or in demo mode its dots on the screen. */
    fun countIn(place: HueGroup): Int = if (demo) place.lightIds.size else lightsOf(place).size

    val targetCount: Int
        get() = currentPlace?.let { countIn(it) } ?: 0

    /** Whether "all dots at once" can be sent as a single room command. */
    val groupAvailable: Boolean
        get() = demo || currentPlace?.groupedLightId != null

    val targetLabel: String
        get() {
            val place = currentPlace
            return when {
                place != null -> labelOf(place)
                refreshing -> L10n.homeLoadingLights
                else -> L10n.homeNoLightsFound
            }
        }

    /** A place and how many lights it has: "Office · 3 lights", in demo mode "Demo room · 6 dots". */
    fun labelOf(place: HueGroup): String = L10n.commonTwoParts(
        place.name,
        if (demo) L10n.countDots(place.lightIds.size) else lightCount(place.lightIds.size),
    )

    fun choosePlace(id: String) {
        if (allPlaces.none { it.id == id }) return
        if (demo) {
            demoPlaceId = id
        } else if (id != selectedGroupId) {
            selectedGroupId = id
            storage.selectedGroupId = id
        }
    }

    /** The show playing in a place, or null. */
    fun sessionIn(placeId: String?): PlaceSession? = sessions.firstOrNull { it.place.id == placeId }

    /** The show playing in the current place, or null. */
    val sessionHere: PlaceSession?
        get() = sessionIn(currentPlace?.id)

    /** Whether the show plays anywhere. */
    fun isPlaying(showId: String): Boolean = sessions.any { it.config.id == showId }

    // endregion

    // region Navigation

    fun open(screen: Screen) {
        if (stack.lastOrNull() != screen) stack.add(screen)
    }

    /**
     * Opens the screen of the show [showId] on top of whatever is open, for a link, the notification or a
     * shortcut. Returns false when there is no such show or the app has no lights or demo mode to show it on.
     */
    fun openShow(showId: String): Boolean {
        if (phase != Phase.READY || showFor(showId) == null) return false
        stack.removeAll { it is Screen.Show }
        stack.add(Screen.Show(showId))
        return true
    }

    /**
     * Opens the screen of the show that was asked for and has it start the show, as if Play had been pressed
     * there, in the place the request names or else in the current place.
     */
    fun openShowAndPlay(request: PlayRequest) {
        if (openShow(request.showId)) playRequest = request
    }

    /**
     * Whether the request to play can be acted on now. Right after the app has started the lights are still
     * being fetched: a request waits for them, and one that names a place waits until the places are known.
     */
    val playRequestIsReady: Boolean
        get() = !refreshing || (playRequest?.place == null && targetCount > 0)

    /**
     * The screen of [showId] takes up the request to play it. Returns false when there was none for it. A
     * request that names a place makes that place the current one; when the bridge has no such place the
     * request is refused with a message, and the show plays nowhere else instead.
     */
    fun takePlayRequest(showId: String): Boolean {
        val asked = playRequest?.takeIf { it.showId == showId } ?: return false
        playRequest = null
        val named = asked.place ?: return true
        val place = placeInfos().named(named)
        if (place == null) {
            notice = L10n.intentErrorUnknownPlace
            return false
        }
        choosePlace(place.id)
        return true
    }

    /** Leaves the top screen. Returns false when there was nothing to leave. */
    fun back(): Boolean {
        if (stack.isEmpty()) return false
        val left = stack.removeAt(stack.lastIndex)
        if (left is Screen.Pairing) cancelPairing()
        if (left is Screen.Editor) forgetDraft()
        return true
    }

    // endregion

    // region Finding and pairing a bridge

    fun startScan() {
        scanJob?.cancel()
        discovered.clear()
        scanning = true
        val job = viewModelScope.launch {
            withTimeoutOrNull(SCAN_MS) {
                discovery.search().collect { found ->
                    if (discovered.none { it.id == found.id }) discovered.add(found)
                }
            }
        }
        scanJob = job
        job.invokeOnCompletion {
            // A newer scan may already have taken over; only the current one may say "finished".
            if (scanJob === job) scanning = false
        }
    }

    /**
     * Checks a typed address. Returns null and moves on to pairing when a bridge answers there, or a message
     * saying what went wrong.
     */
    suspend fun connectManually(address: String): String? = try {
        val found = discovery.probe(address)
        if (discovered.none { it.id == found.id }) discovered.add(found)
        beginPairing(found)
        null
    } catch (e: HueException) {
        if (e is HueException.Api) e.message else L10n.connectNoBridgeAtAddress
    }

    fun beginPairing(target: DiscoveredBridge) {
        pairJob?.cancel()
        pairTarget = target
        open(Screen.Pairing)
        if (target.modelId == FIRST_GENERATION_MODEL) {
            pairState = PairState.Failed(L10n.connectOldBridge)
            return
        }
        pairState = PairState.Waiting(PAIR_SECONDS)
        pairJob = viewModelScope.launch {
            val trust = BridgeTrust(expectedFingerprint = null)
            val client = HueApi(HttpsTransport(target.host, trust))
            var note: String? = null
            for (second in 0 until PAIR_SECONDS) {
                pairState = PairState.Waiting(PAIR_SECONDS - second, note)
                if (second % PAIR_POLL_SECONDS == 0) {
                    try {
                        val key = client.createAppKey()
                        val fingerprint = trust.seenFingerprint
                        if (fingerprint == null) {
                            pairState = PairState.Failed(L10n.pairNoIdentity)
                        } else {
                            finishPairing(target, key, fingerprint)
                        }
                        return@launch
                    } catch (e: HueException.LinkButtonNotPressed) {
                        note = null
                    } catch (e: HueException) {
                        note = e.message
                    }
                }
                delay(1_000)
            }
            pairState = PairState.TimedOut
        }
    }

    private fun cancelPairing() {
        pairJob?.cancel()
        pairJob = null
        pairState = PairState.Idle
        pairTarget = null
    }

    private fun finishPairing(target: DiscoveredBridge, key: String, fingerprint: String) {
        if (!secrets.put(APP_KEY, key)) {
            pairState = PairState.Failed(L10n.pairKeyNotStored)
            return
        }
        val paired = PairedBridge(
            id = target.id,
            host = target.host,
            name = target.name ?: L10n.hueBridge,
            fingerprint = fingerprint,
        )
        storage.saveBridge(paired)
        storage.demo = false
        scanJob?.cancel()
        bridge = paired
        appKey = key
        demo = false
        errorMessage = null
        needsPairing = false
        lights = emptyList()
        groups = emptyList()
        selectedGroupId = null
        openSession(paired, key)
        clearStack()
        pairState = PairState.Idle
        pairTarget = null
        phase = Phase.READY
        refresh()
    }

    fun disconnectBridge() {
        stopAll()
        scanJob?.cancel()
        secrets.remove(APP_KEY)
        storage.clearBridge()
        // The old queue is left to finish putting the lights back; it is just no longer ours.
        queue = null
        api = null
        appKey = null
        bridge = null
        lights = emptyList()
        groups = emptyList()
        selectedGroupId = null
        errorMessage = null
        needsPairing = false
        clearStack()
        phase = Phase.CONNECT
        startScan()
    }

    // endregion

    // region Demo mode

    fun enterDemo() {
        scanJob?.cancel()
        cancelPairing()
        demo = true
        storage.demo = true
        clearStack()
        phase = Phase.READY
    }

    fun leaveDemo() {
        stopAll()
        demo = false
        storage.demo = false
        clearStack()
        if (bridge != null && appKey != null) {
            phase = Phase.READY
            refresh()
        } else {
            phase = Phase.CONNECT
            startScan()
        }
    }

    // endregion

    // region Lights and rooms

    fun refresh() {
        if (demo || refreshing) return
        val current = bridge ?: return
        refreshing = true
        viewModelScope.launch {
            try {
                try {
                    loadLights()
                } catch (e: HueException.Unreachable) {
                    // The router may have given the bridge a new address: look for it by its id.
                    if (!relocate(current)) throw e
                    loadLights()
                }
                errorMessage = null
                needsPairing = false
            } catch (e: HueException) {
                report(e)
            } finally {
                refreshing = false
            }
        }
    }

    private suspend fun loadLights() {
        val client = api ?: return
        val freshLights = client.fetchLights()
        val freshGroups = client.fetchGroups(freshLights)
        lights = freshLights
        groups = freshGroups
        if (freshGroups.none { it.id == selectedGroupId }) {
            val fallback = defaultGroup(freshGroups)?.id
            selectedGroupId = fallback
            storage.selectedGroupId = fallback
        }
    }

    private suspend fun relocate(current: PairedBridge): Boolean {
        val key = appKey ?: return false
        val found = withTimeoutOrNull(RELOCATE_MS) {
            discovery.search().firstOrNull { it.id == current.id }
        } ?: return false
        if (found.host == current.host) return false
        val moved = current.copy(host = found.host)
        storage.saveBridge(moved)
        bridge = moved
        // The pinned certificate still has to match at the new address.
        openSession(moved, key)
        return true
    }

    private fun openSession(target: PairedBridge, key: String) {
        queue?.clear()
        // What was waiting to put lights back went with the old queue.
        playingPlaces.records.forgetLeaving()
        val client = HueApi(HttpsTransport(target.host, BridgeTrust(target.fingerprint)), key)
        api = client
        failureStreak = 0
        queue = CommandQueue(
            scope = sendScope,
            send = { command -> client.put(command) },
            onFailure = { command, error -> onCommandFailed(command, error) },
            onSuccess = { command ->
                failureStreak = 0
                playingPlaces.commandSent(command)
            },
        )
    }

    // endregion

    // region The user's own shows

    /** Every show there is: the built-in ones, then the user's own. */
    val allShows: List<ShowConfig>
        get() = ShowCatalog.all + customShows.map { it.toConfig() }

    fun showFor(id: String): ShowConfig? =
        ShowCatalog.byId(id) ?: customShows.firstOrNull { it.id == id }?.toConfig()

    /** A fresh show to start editing from. It is not kept until [saveCustomShow] is called with it. */
    fun newCustomShow(): CustomShow {
        val taken = customShows.map { it.name }.toSet()
        var name = CustomShow.DEFAULT_NAME
        var number = 2
        while (name in taken) {
            name = L10n.customNumberedName(CustomShow.DEFAULT_NAME, number)
            number += 1
        }
        return CustomShow(CustomShow.ID_PREFIX + UUID.randomUUID(), name, CustomShow.starterSteps())
    }

    fun saveCustomShow(show: CustomShow) {
        val clean = show.sanitized()
        // The steps may have changed under a running show, so it ends first, wherever it plays.
        stopEverywhere(clean.id)
        val index = customShows.indexOfFirst { it.id == clean.id }
        if (index >= 0) customShows[index] = clean else customShows.add(clean)
        storage.saveCustomShows(customShows)
        ShowShortcuts.renamed(app, clean.toConfig())
    }

    fun deleteCustomShow(id: String) {
        stopEverywhere(id)
        if (!customShows.removeAll { it.id == id }) return
        tunings.remove(id)
        storage.removeTuning(id)
        // Deleting a show deletes its sound.
        removeSound(id)
        storage.saveCustomShows(customShows)
        storage.recentShowIds = storage.recentShowIds - id
        ShowShortcuts.forget(app, id)
    }

    // region Shows from a link

    /**
     * A link arrived, from another app or pasted in by the user. What it holds is shown for the user to add
     * or leave; it is never played and nothing is kept yet. A show the user already has is opened instead.
     * Returns false, and says so in [notice], when [text] holds no show the app can read.
     */
    fun receiveLink(text: String?): Boolean {
        val shared = ShareLink.read(text)
        if (shared == null) {
            notice = L10n.importInvalid
            return false
        }
        val arriving = incomingAsShow(shared)
        val existing = customShows.firstOrNull { ShareLink.same(it, arriving) }
        if (existing != null) {
            incomingShow = null
            openShow(existing.id)
            notice = L10n.importAlready
        } else {
            incomingShow = shared
        }
        return true
    }

    /** The show waiting in [incomingShow] as it would be kept, for its preview. */
    fun incomingAsShow(shared: SharedShow): CustomShow =
        shared.toCustomShow(CustomShow.ID_PREFIX + "incoming", CustomShow.DEFAULT_NAME)

    /**
     * Keeps the show that arrived as a new show of the user's own, and opens its screen. It does not play.
     * Before a bridge or demo mode is chosen there is no screen to open it on, and nothing on the Connect
     * screen would tell that the show was kept; then [notice] says so.
     */
    fun addIncomingShow() {
        val shared = incomingShow ?: return
        incomingShow = null
        // A new id made here: a link never replaces a show.
        val added = shared.toCustomShow(CustomShow.ID_PREFIX + UUID.randomUUID(), CustomShow.DEFAULT_NAME)
        saveCustomShow(added)
        if (!openShow(added.id)) notice = L10n.importNote
    }

    fun dismissIncomingShow() {
        incomingShow = null
    }

    fun dismissNotice() {
        notice = null
    }

    // endregion

    /** Opens the editor on the user's show [showId], or on a new show when it is null or unknown. */
    fun openEditor(showId: String?) {
        val existing = customShows.firstOrNull { it.id == showId }
        val draft = existing ?: newCustomShow()
        editorOriginal = draft
        editorDraft = draft
        editorIsNew = existing == null
        open(Screen.Editor(existing?.id))
    }

    fun updateDraft(show: CustomShow) {
        if (editorDraft != null) editorDraft = show
    }

    /** Whether the editor holds changes that have not been saved. */
    val editorHasChanges: Boolean
        get() = editorDraft != editorOriginal

    /** Keeps the editor's show and moves on to its own screen, where it can be played. */
    fun saveDraft() {
        val draft = editorDraft ?: return
        saveCustomShow(draft)
        closeEditor()
        open(Screen.Show(draft.id))
    }

    /** Deletes the show open in the editor and returns to the home screen. */
    fun deleteDraft() {
        val draft = editorDraft ?: return
        closeEditor()
        stack.removeAll { it == Screen.Show(draft.id) }
        deleteCustomShow(draft.id)
    }

    private fun closeEditor() {
        stack.removeAll { it is Screen.Editor }
        forgetDraft()
    }

    /** Back to the root screen of the phase, dropping an open editor's unsaved show with it. */
    private fun clearStack() {
        stack.clear()
        forgetDraft()
    }

    private fun forgetDraft() {
        editorDraft = null
        editorOriginal = null
        editorIsNew = false
    }

    // endregion

    // region Shows

    fun tuningFor(showId: String): ShowTuning = tunings[showId] ?: ShowTuning()

    /** Speed and brightness belong to the show, so a show that plays in two places has the same in both. */
    fun setSpeed(showId: String, speed: Double) {
        val tuning = tuningFor(showId).copy(speed = speed.coerceIn(ShowTuning.MIN_SPEED, ShowTuning.MAX_SPEED))
        tunings[showId] = tuning
        for (session in sessions) if (session.config.id == showId) session.engine.speed = tuning.speed
    }

    fun setBrightness(showId: String, brightness: Double) {
        val tuning = tuningFor(showId)
            .copy(brightness = brightness.coerceIn(ShowTuning.MIN_BRIGHTNESS, ShowTuning.MAX_BRIGHTNESS))
        tunings[showId] = tuning
        for (session in sessions) if (session.config.id == showId) session.engine.brightness = tuning.brightness
    }

    /** Remembers the show's tuning for next time; called when a slider is let go. */
    fun saveTuning(showId: String) {
        storage.saveTuning(showId, tuningFor(showId))
    }

    /**
     * What to ask the user for before [config] starts, as system permissions; empty when there is nothing to
     * ask. Showing notifications is asked once, the first time a show is played, because the notification is
     * what lets a show carry on behind other apps. The microphone is asked for by the show that listens.
     */
    fun permissionsToAskBeforePlaying(config: ShowConfig): List<String> {
        val wanted = ArrayList<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !storage.askedToNotify &&
            !granted(Manifest.permission.POST_NOTIFICATIONS)
        ) {
            storage.askedToNotify = true
            wanted += Manifest.permission.POST_NOTIFICATIONS
        }
        if (config.listens && !microphone.isAllowed) wanted += Manifest.permission.RECORD_AUDIO
        return wanted
    }

    private fun granted(permission: String): Boolean =
        ContextCompat.checkSelfPermission(app, permission) == PackageManager.PERMISSION_GRANTED

    /**
     * Starts a show in [place], which is the current place unless another is given. It takes the place of the
     * show playing there, and the shows of the places that share a light with it stop first; the shows of
     * every other place play on (spec/rooms.md).
     */
    fun startShow(config: ShowConfig, place: HueGroup? = currentPlace) {
        if (starting) return
        if (config.listens && !microphone.isAllowed) {
            // Without the microphone the show would sit in the dark; its screen says how to allow it.
            microphoneBlocked = true
            return
        }
        val tuning = tuningFor(config.id)
        val listening = if (config.listens) ({ microphone.reading() }) else null

        if (demo) {
            val dots = place ?: return
            aboutToStart(config)
            // Nothing to wait for in demo mode, so this has started the show by the time it returns.
            startJob = viewModelScope.launch {
                val request = PlayingPlaces.Start(dots, config, tuning, lights = null, restore = false, soundSource = listening)
                playingPlaces.start(request)?.let { rememberPlayed(config) }
            }
            return
        }

        val client = api ?: return
        val targets = place?.let { lightsOf(it) }.orEmpty()
        if (place == null || targets.isEmpty()) {
            errorMessage = L10n.errorNoPlayableLights
            return
        }

        starting = true
        aboutToStart(config)
        startJob = viewModelScope.launch {
            try {
                failureStreak = 0
                val request = PlayingPlaces.Start(
                    place = place,
                    config = config,
                    tuning = tuning,
                    lights = targets,
                    restore = restoreOnStop,
                    // How the lights are before the first show touches them, to put them back afterwards.
                    fetch = {
                        val fresh = client.fetchLights()
                        if (api === client) lights = fresh
                        fresh
                    },
                    soundSource = listening,
                )
                if (playingPlaces.start(request) != null) {
                    errorMessage = null
                    rememberPlayed(config)
                }
            } catch (e: HueException) {
                report(e)
            } finally {
                starting = false
            }
        }
    }

    /** What a new show does to the rest, before it is there: the notification is back, and so is its sound. */
    private fun aboutToStart(config: ShowConfig) {
        notificationDismissed = false
        microphoneBlocked = false
        if (sounds[config.id] != null) {
            sound.forgive(config.id)
            sound.wake()
            refreshMissingSounds()
        }
    }

    /** Keeps the shortcuts under the app's icon on the shows played most recently. */
    private fun rememberPlayed(config: ShowConfig) {
        val recent = ShowShortcuts.recentAfter(storage.recentShowIds, config.id)
        storage.recentShowIds = recent
        ShowShortcuts.played(app, recent.mapNotNull { showFor(it) })
    }

    /**
     * Ends the show of one place, the current place unless another is named, and, when asked, puts its lights
     * back the way they were. The shows of the other places play on. Returns false when none played there.
     */
    fun stopShow(placeId: String? = currentPlace?.id, restore: Boolean = restoreOnStop): Boolean {
        if (placeId == null || !playingPlaces.stop(placeId, restore)) return false
        holdUntilSent()
        return true
    }

    /** Ends every show: "Stop all". Returns how many there were. */
    fun stopAll(restore: Boolean = restoreOnStop): Int {
        val stopped = playingPlaces.stopAll(restore)
        if (stopped > 0) holdUntilSent()
        return stopped
    }

    private fun stopEverywhere(showId: String) {
        for (session in playingPlaces.sessions) if (session.config.id == showId) stopShow(session.place.id)
    }

    /**
     * Lets a show carry on that the person paused from the controls of its sound, which is the one way to
     * pause one. Its sound goes on from where it was.
     */
    fun carryOn(placeId: String) {
        if (cue?.placeId == placeId) sound.wake()
        playingPlaces.pauseByUser(placeId, paused = false)
    }

    /**
     * Keeps the app alive, through the service, until what is queued for the bridge has gone out. Without it
     * a show stopped from its notification could leave the lights as they were at that moment, because the
     * system may put an app that has nothing left to show to sleep at once.
     */
    private fun holdUntilSent() {
        val sender = queue ?: return
        val turn = ++drainTurn
        ShowRemote.sending.value = true
        lastDrain = sendScope.launch {
            withTimeoutOrNull(MAX_DRAIN_MS) {
                while (!sender.isIdle) delay(DRAIN_POLL_MS)
            }
            if (turn == drainTurn) ShowRemote.sending.value = false
        }
    }

    /** The list of playing places changed: the screens hear of it, and everything that hangs on it settles. */
    private fun onPlayingChanged() {
        val now = playingPlaces.sessions
        sessions.clear()
        sessions.addAll(now)
        settle()
    }

    /**
     * Brings everything that hangs on whether the shows may run into line with how things are now: each
     * engine runs or waits, the microphone is open or closed, the one sound that is heard is the right one,
     * and the notification is up, and says the right thing, or is gone. It is called whenever one of the
     * things it looks at has changed.
     */
    private fun settle() {
        canNotify = ShowNotification.canShow(app)
        val all = playingPlaces.sessions
        if (all.isEmpty()) {
            microphone.stop()
            follow(null, null)
            ShowRemote.nowPlaying.value = null
            return
        }
        val notify = canNotify && !notificationDismissed
        for (session in all) {
            val mayRun = !session.pausedByUser && showMayRun(
                onScreen = !inBackground,
                notificationShowing = notify && ShowRemote.keptAlive.value,
                listens = session.config.listens,
            )
            if (mayRun) session.engine.resume() else session.engine.pause()
        }
        // A show that waits sends nothing, so the others have the bridge to themselves meanwhile.
        playingPlaces.shareTheBudget()

        // Every show that listens follows the same microphone.
        val listening = all.filter { it.config.listens }
        if (listening.isNotEmpty() && !inBackground) {
            if (!microphone.start()) {
                // Each stop settles again, so there is nothing left to do here afterwards.
                for (session in listening) stopShow(session.place.id)
                errorMessage = L10n.showMicrophoneUnavailable
                return
            }
        } else {
            microphone.stop()
        }

        val heard = soundCue(all)
        val status = PlayingStatus(
            places = all.map { describe(it) },
            sound = heard?.let { SoundStatus(placeId = it.placeId, sounding = it.playing && sound.free) },
        )
        follow(heard, status)
        ShowRemote.nowPlaying.value = if (notify) status else null
        if (notify && !ShowRemote.keptAlive.value && !inBackground) ShowService.start(app)
    }

    private fun describe(session: PlaceSession) = NowPlaying(
        showId = session.config.id,
        showName = session.config.name,
        placeId = session.place.id,
        placeName = session.place.name,
        demo = demo,
        lightCount = session.engine.count,
        paused = session.engine.isPaused,
        listens = session.config.listens,
        startedAtMs = session.startedAtMs,
    )

    private fun onCommandFailed(command: HueCommand, error: Throwable) {
        playingPlaces.commandFailed(command)
        if (error is HueException.Unauthorized || error is HueException.CertificateChanged) {
            stopAll(restore = false)
            report(error)
            return
        }
        failureStreak += 1
        if (failureStreak >= MAX_FAILURES) {
            failureStreak = 0
            // The bridge cannot be reached: every show stops.
            errorMessage = if (stopAll(restore = false) > 0) L10n.errorBridgeLost else L10n.hueErrorUnreachable
        }
    }

    // endregion

    // region The sound of a show

    /**
     * The one sound to be heard (spec/show-sound.md): that of the show started last among those that have
     * one. It waits while its show waits. A show whose copy is gone or cannot be played counts as having none.
     */
    private fun soundCue(all: List<PlaceSession>): SoundCue? {
        val broken = sound.state.value.failed
        val owner = SoundRules.owner(all) { session ->
            val id = session.config.id
            sounds[id] != null && id !in broken && soundFiles.has(id)
        } ?: return null
        val id = owner.config.id
        val info = sounds[id] ?: return null
        return SoundCue(
            key = "${owner.order}/${soundVersions[id] ?: 0}",
            showId = id,
            placeId = owner.place.id,
            path = soundFiles.fileFor(id).path,
            volume = info.volume,
            playing = !owner.engine.isPaused,
        )
    }

    /** Tells the player which sound is to be heard, and what its controls say about it. */
    private fun follow(heard: SoundCue?, status: PlayingStatus?) {
        cue = heard
        val words = status?.takeIf { heard != null }?.let { NotificationContent.of(it) }
        sound.follow(heard, words?.let { ShowSound.About(it.title, it.text, it.stopLabel) })
    }

    /** A show's sound is missing when it has one and the copy is gone, or could not be played. */
    private fun refreshMissingSounds() {
        val broken = sound.state.value.failed
        val missing = sounds.keys.filter { it in broken || !soundFiles.has(it) }.toSet()
        if (missing != missingSounds) missingSounds = missing
    }

    /** Changes how loud a show's sound is, at once if it is the one that is heard. */
    fun setSoundVolume(showId: String, volume: Double) {
        val info = sounds[showId] ?: return
        sounds[showId] = info.copy(volume = volume.coerceIn(ShowSoundInfo.MIN_VOLUME, ShowSoundInfo.MAX_VOLUME))
        if (cue?.showId == showId) settle()
    }

    /** Remembers the volume for next time; called when the slider is let go. */
    fun saveSoundVolume(showId: String) {
        sounds[showId]?.let { storage.saveSound(showId, it) }
    }

    /**
     * Gives the show [showId] the audio file the person picked. The file is copied into the app's own
     * storage, so the original can be moved or deleted, and tried out. One the device cannot play, or one
     * larger than 100 MB, is refused with a message and nothing changes.
     */
    fun addSound(showId: String, picked: Uri) {
        val show = showFor(showId) ?: return
        // A show that listens has no sound of its own: it would hear itself.
        if (addingSound || show.listens) return
        addingSound = true
        viewModelScope.launch {
            var copy: File? = null
            try {
                val name = withContext(Dispatchers.IO) { nameOf(picked) }
                copy = withContext(Dispatchers.IO) { copyOf(showId, picked) }
                val incoming = copy
                when {
                    incoming == null -> notice = L10n.showSoundTooLarge
                    !ShowSound.canPlay(app, incoming) || !soundFiles.keep(showId, incoming) -> {
                        incoming.delete()
                        notice = L10n.showSoundUnplayable
                    }
                    else -> {
                        val info = ShowSoundInfo(name, sounds[showId]?.volume ?: ShowSoundInfo.DEFAULT_VOLUME)
                        sounds[showId] = info
                        storage.saveSound(showId, info)
                        soundVersions[showId] = (soundVersions[showId] ?: 0) + 1
                        sound.forgive(showId)
                        refreshMissingSounds()
                        // If the show is playing, its new sound takes over from the one before.
                        if (sessions.isNotEmpty()) settle()
                    }
                }
            } catch (e: IOException) {
                copy?.delete()
                notice = L10n.showSoundUnplayable
            } catch (e: SecurityException) {
                // The file's owner no longer lets the app read it.
                copy?.delete()
                notice = L10n.showSoundUnplayable
            } finally {
                addingSound = false
            }
        }
    }

    /** The name the picked file has, for showing; it is never used to find the file again. */
    private fun nameOf(picked: Uri): String {
        var name: String? = null
        app.contentResolver.query(picked, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { row ->
            val column = row.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (column >= 0 && row.moveToFirst() && !row.isNull(column)) name = row.getString(column)
        }
        return name?.trim()?.take(MAX_SOUND_NAME)?.takeIf { it.isNotEmpty() } ?: L10n.showSoundTitle
    }

    /** The app's own copy of the picked file, or null when the file is larger than a sound may be. */
    private fun copyOf(showId: String, picked: Uri): File? {
        val stream = app.contentResolver.openInputStream(picked) ?: throw IOException("The picked file cannot be opened")
        return stream.use { soundFiles.copyIn(showId, it) }
    }

    /** Takes the sound away from a show and deletes the copy. */
    fun removeSound(showId: String) {
        val had = sounds.remove(showId) != null
        storage.removeSound(showId)
        soundFiles.delete(showId)
        if (!had) return
        sound.forgive(showId)
        refreshMissingSounds()
        if (sessions.isNotEmpty()) settle()
    }

    /** Whether the sound that is heard, or would be if nothing had taken it over, is this show's. */
    fun soundIsOf(showId: String): Boolean = soundState.showId == showId

    /** Another app took the device's sound; the person asks for the show's sound again. */
    fun playSoundAgain() {
        sound.wake()
        if (sessions.isNotEmpty()) settle()
    }

    // endregion

    // region Settings and lifecycle

    fun updateRestoreOnStop(enabled: Boolean) {
        restoreOnStop = enabled
        storage.restoreOnStop = enabled
    }

    fun updateKeepAwake(enabled: Boolean) {
        keepAwake = enabled
        storage.keepAwake = enabled
    }

    fun updateAppearance(value: Appearance) {
        appearance = value
        storage.appearance = value
        SystemAppearance.tell(app, value)
    }

    /**
     * The app is no longer visible. A show carries on while its notification is up; without one it stops
     * sending and the lights hold their last state until the app is back. Live Sound always waits, because it
     * only listens while the app is on screen.
     */
    fun onBackground() {
        inBackground = true
        settle()
    }

    fun onForeground() {
        inBackground = false
        // The user may have allowed the microphone in the system settings in the meantime.
        if (microphone.isAllowed) microphoneBlocked = false
        settle()
    }

    /**
     * The app's last screen is gone, for example because the app was swiped away: every show ends as Stop
     * would end it. [viewModelScope] is already cancelled here; the commands that put the lights back go out
     * on [sendScope], which is closed once they have.
     */
    override fun onCleared() {
        stopAll()
        ShowRemote.detach(this)
        sound.close()
        val draining = lastDrain
        sendScope.launch {
            draining?.join()
            sendScope.cancel()
        }
        super.onCleared()
    }

    // endregion

    // region For the notification, the launcher shortcuts and assistants

    override val shows: List<ShowConfig> get() = allShows

    override val places: List<PlaceInfo> get() = placeInfos()

    override val playing: List<NowPlaying> get() = playingPlaces.sessions.map { describe(it) }

    private fun placeInfos(): List<PlaceInfo> {
        val current = currentPlace?.id
        return allPlaces.map { PlaceInfo(it.id, it.name, it.kind, lightCount = countIn(it), current = it.id == current) }
    }

    override fun brightnessOf(showId: String): Double = tuningFor(showId).brightness

    override fun changeBrightness(showId: String, brightness: Double) {
        setBrightness(showId, brightness)
        saveTuning(showId)
    }

    /**
     * Starts a show for an assistant, in the place it names or else in the current place. That is possible
     * while the app is on screen, or while another show is already playing behind other apps. In every other
     * case nothing is started and the answer says so: the system does not let an app begin work of this kind
     * from the background, and a show nobody can see or stop must not start. A place that is named and that
     * the bridge does not have is refused; the show is not started anywhere else.
     */
    override suspend fun play(showId: String, place: String?): PlayOutcome {
        val config = showFor(showId) ?: return PlayOutcome.Failed(null)
        if (phase != Phase.READY) return PlayOutcome.NotSetUp
        if (place != null && !refreshing && placeInfos().named(place) == null) return PlayOutcome.NoSuchPlace
        val runsBehind = !config.listens && ShowRemote.keptAlive.value && !notificationDismissed &&
            ShowNotification.canShow(app)
        if (inBackground && !runsBehind) return PlayOutcome.NeedsAppOnScreen
        if (config.listens && !microphone.isAllowed) return PlayOutcome.NeedsMicrophone

        // Right after the app has started, the lights are still being fetched.
        withTimeoutOrNull(MAX_REFRESH_WAIT_MS) {
            while (refreshing) delay(DRAIN_POLL_MS)
        }
        val target = if (place == null) {
            currentPlace
        } else {
            val named = placeInfos().named(place) ?: return PlayOutcome.NoSuchPlace
            allPlaces.firstOrNull { it.id == named.id }
        }
        startShow(config, target)
        startJob?.join()
        return if (target != null && sessionIn(target.id)?.config?.id == config.id) {
            PlayOutcome.Started
        } else {
            PlayOutcome.Failed(errorMessage)
        }
    }

    /** Stops the show of the place that is named, or every show when none is: "Stop" without a place stops all. */
    override fun stop(place: String?): Int? {
        if (place == null) return stopAll()
        val named = placeInfos().named(place) ?: return null
        return if (stopShow(named.id)) 1 else 0
    }

    override fun onNotificationDismissed() {
        notificationDismissed = true
        settle()
    }

    override fun onKeepAliveChanged() {
        settle()
    }

    /** Pause, on the controls of the sound: the show it belongs to waits, and the sound with it. */
    override fun pauseSoundingShow() {
        val placeId = cue?.placeId ?: return
        playingPlaces.pauseByUser(placeId, paused = true)
    }

    /** Play, on those controls: the show carries on, and the sound is asked for again if something took it. */
    override fun carryOnSoundingShow() {
        val placeId = cue?.placeId ?: return
        sound.wake()
        if (!playingPlaces.pauseByUser(placeId, paused = false)) settle()
    }

    // endregion

    private fun report(error: HueException) {
        errorMessage = error.message
        if (error is HueException.Unauthorized || error is HueException.CertificateChanged) needsPairing = true
    }

    private fun defaultGroup(candidates: List<HueGroup>): HueGroup? =
        candidates.firstOrNull { it.kind == GroupKind.ROOM } ?: candidates.firstOrNull()

    companion object {
        const val DEMO_DOTS = 6
        private const val APP_KEY = "bridge.appKey"
        private const val FIRST_GENERATION_MODEL = "BSB001"
        private const val PAIR_SECONDS = 30
        private const val PAIR_POLL_SECONDS = 2
        private const val SCAN_MS = 12_000L
        private const val RELOCATE_MS = 5_000L
        private const val MAX_FAILURES = 8

        /** Longer than putting fifty lights back takes; after it the app stops waiting for the bridge. */
        private const val MAX_DRAIN_MS = 10_000L
        private const val DRAIN_POLL_MS = 50L

        /** How long an assistant's request to play waits for the lights to be fetched. */
        private const val MAX_REFRESH_WAIT_MS = 10_000L

        /** The longest name of a sound's file that is kept for showing. */
        private const val MAX_SOUND_NAME = 120

        fun lightCount(count: Int): String = L10n.countLights(count)
    }
}
