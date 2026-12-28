package com.lightofdot.app

import android.Manifest
import android.app.Application
import android.content.pm.PackageManager
import android.os.Build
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
import com.lightofdot.app.playback.LivePlayer
import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.playback.PlayOutcome
import com.lightofdot.app.playback.ShowNotification
import com.lightofdot.app.playback.ShowRemote
import com.lightofdot.app.playback.ShowService
import com.lightofdot.app.playback.showMayRun
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.HueShowOutput
import com.lightofdot.app.shows.ShareLink
import com.lightofdot.app.shows.SharedShow
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowEngine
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
import kotlinx.coroutines.withTimeoutOrNull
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
 * It also owns the show that is playing. The notification, the launcher shortcuts and assistants reach that
 * show through [ShowRemote], where this view model attaches itself as the [LivePlayer].
 */
class AppViewModel(application: Application) : AndroidViewModel(application), LivePlayer {

    private val app: Application get() = getApplication()
    private val storage = Storage(application)
    private val secrets = SecretStore(application)
    private val discovery = HueDiscovery(application)
    private val microphone = Microphone(application)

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

    var activeShowId by mutableStateOf<String?>(null)
        private set
    var activeEngine by mutableStateOf<ShowEngine?>(null)
        private set
    var starting by mutableStateOf(false)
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
    var playRequest by mutableStateOf<String?>(null)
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
    private var output: HueShowOutput? = null

    /** The target lights as they were before the first show started; put back when the show stops. */
    private var snapshot: List<HueLight>? = null
    private var failureStreak = 0

    /** Changes whenever a show is stopped, so a start that was still waiting for the bridge gives up. */
    private var startToken = 0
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

    /** When the show that is playing started, on the wall clock. */
    private var startedAtMs = 0L

    /** The user swiped the notification of the show that is playing away; it stays away until the next show. */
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

    // region Target

    val selectedGroup: HueGroup?
        get() = groups.firstOrNull { it.id == selectedGroupId } ?: defaultGroup(groups)

    /** The lights a show would run on, in dot order. */
    val targetLights: List<HueLight>
        get() {
            val group = selectedGroup ?: return emptyList()
            val byId = lights.associateBy { it.id }
            return group.lightIds.mapNotNull { byId[it] }
        }

    val targetCount: Int
        get() = if (demo) DEMO_DOTS else targetLights.size

    /** Whether "all dots at once" can be sent as a single room command. */
    val groupAvailable: Boolean
        get() = demo || selectedGroup?.groupedLightId != null

    val targetLabel: String
        get() {
            if (demo) return L10n.commonTwoParts(L10n.demoRoom, L10n.countDots(DEMO_DOTS))
            val group = selectedGroup
            return when {
                group != null -> L10n.commonTwoParts(group.name, lightCount(group.lightIds.size))
                refreshing -> L10n.homeLoadingLights
                else -> L10n.homeNoLightsFound
            }
        }

    fun selectGroup(id: String) {
        if (id == selectedGroupId) return
        // The dots belong to the old room, so a running (or just starting) show ends there first.
        if (activeShowId != null || starting) stopShow()
        selectedGroupId = id
        storage.selectedGroupId = id
    }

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

    /** Opens the screen of the show [showId] and has it start the show, as if Play had been pressed there. */
    fun openShowAndPlay(showId: String) {
        if (openShow(showId)) playRequest = showId
    }

    /** The screen of [showId] takes up the request to play it. Returns false when there was none for it. */
    fun takePlayRequest(showId: String): Boolean {
        if (playRequest != showId) return false
        playRequest = null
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
        stopShow()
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
        stopShow()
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
        val client = HueApi(HttpsTransport(target.host, BridgeTrust(target.fingerprint)), key)
        api = client
        failureStreak = 0
        queue = CommandQueue(
            scope = sendScope,
            send = { command -> client.put(command) },
            onFailure = { command, error -> onCommandFailed(command, error) },
            onSuccess = { failureStreak = 0 },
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
        // The steps may have changed under a running show, so it ends first.
        if (activeShowId == clean.id) stopShow()
        val index = customShows.indexOfFirst { it.id == clean.id }
        if (index >= 0) customShows[index] = clean else customShows.add(clean)
        storage.saveCustomShows(customShows)
        ShowShortcuts.renamed(app, clean.toConfig())
    }

    fun deleteCustomShow(id: String) {
        if (activeShowId == id) stopShow()
        if (!customShows.removeAll { it.id == id }) return
        tunings.remove(id)
        storage.removeTuning(id)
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

    fun setSpeed(showId: String, speed: Double) {
        val tuning = tuningFor(showId).copy(speed = speed.coerceIn(ShowTuning.MIN_SPEED, ShowTuning.MAX_SPEED))
        tunings[showId] = tuning
        if (activeShowId == showId) activeEngine?.speed = tuning.speed
    }

    fun setBrightness(showId: String, brightness: Double) {
        val tuning = tuningFor(showId)
            .copy(brightness = brightness.coerceIn(ShowTuning.MIN_BRIGHTNESS, ShowTuning.MAX_BRIGHTNESS))
        tunings[showId] = tuning
        if (activeShowId == showId) activeEngine?.brightness = tuning.brightness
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

    fun startShow(config: ShowConfig) {
        if (starting) return
        if (config.listens && !microphone.isAllowed) {
            // Without the microphone the show would sit in the dark; its screen says how to allow it.
            microphoneBlocked = true
            return
        }
        val tuning = tuningFor(config.id)

        if (demo) {
            activeEngine?.stop()
            val engine = ShowEngine(config, DEMO_DOTS, groupAvailable = true)
            launchEngine(engine, config, tuning)
            return
        }

        val client = api ?: return
        val group = selectedGroup
        val targets = targetLights
        if (group == null || targets.isEmpty()) {
            errorMessage = L10n.errorNoPlayableLights
            return
        }

        starting = true
        val token = ++startToken
        startJob = viewModelScope.launch {
            try {
                // Switching shows keeps the original snapshot, so stopping still returns to how things were.
                activeEngine?.stop()
                activeEngine = null
                activeShowId = null
                queue?.clear()
                if (snapshot == null) {
                    val fresh = client.fetchLights()
                    // Stopped, moved to another room or disconnected while the bridge was answering.
                    if (token != startToken) return@launch
                    val wanted = targets.map { it.id }.toSet()
                    lights = fresh
                    snapshot = fresh.filter { it.id in wanted }
                }
                failureStreak = 0
                val lightsOut = HueShowOutput(targets, group.groupedLightId) { command -> queue?.submit(command) }
                output = lightsOut
                val engine = ShowEngine(
                    config = config,
                    count = targets.size,
                    groupAvailable = group.groupedLightId != null,
                    output = { frame -> lightsOut.apply(frame) },
                )
                errorMessage = null
                launchEngine(engine, config, tuning)
            } catch (e: HueException) {
                if (token == startToken) report(e)
            } finally {
                starting = false
                // The show this one was to replace is gone even when this one could not start.
                if (activeEngine == null) settle()
            }
        }
    }

    private fun launchEngine(engine: ShowEngine, config: ShowConfig, tuning: ShowTuning) {
        engine.speed = tuning.speed
        engine.brightness = tuning.brightness
        if (config.listens) engine.soundSource = { microphone.reading() }
        activeEngine = engine
        activeShowId = config.id
        startedAtMs = System.currentTimeMillis()
        notificationDismissed = false
        microphoneBlocked = false
        settle()
        // Settling ends the show again when it listens and the microphone could not be opened.
        if (activeEngine !== engine) return
        engine.start(viewModelScope)
        rememberPlayed(config)
    }

    /** Keeps the shortcuts under the app's icon on the shows played most recently. */
    private fun rememberPlayed(config: ShowConfig) {
        val recent = ShowShortcuts.recentAfter(storage.recentShowIds, config.id)
        storage.recentShowIds = recent
        ShowShortcuts.played(app, recent.mapNotNull { showFor(it) })
    }

    /** Ends the running show and, when asked, puts the lights back the way they were. */
    fun stopShow(restore: Boolean = restoreOnStop) {
        startToken += 1
        activeEngine?.stop()
        activeEngine = null
        activeShowId = null
        settle()
        if (demo) return
        val sender = queue
        sender?.clear()
        val before = snapshot
        snapshot = null
        output = null
        if (restore && before != null && sender != null) {
            for (light in before) sender.submit(HueShowOutput.restoreCommand(light))
        }
        if (sender != null) holdUntilSent(sender)
    }

    /**
     * Keeps the app alive, through the service, until what is queued for the bridge has gone out. Without it
     * a show stopped from its notification could leave the lights as they were at that moment, because the
     * system may put an app that has nothing left to show to sleep at once.
     */
    private fun holdUntilSent(sender: CommandQueue) {
        val turn = ++drainTurn
        ShowRemote.sending.value = true
        lastDrain = sendScope.launch {
            withTimeoutOrNull(MAX_DRAIN_MS) {
                while (!sender.isIdle) delay(DRAIN_POLL_MS)
            }
            if (turn == drainTurn) ShowRemote.sending.value = false
        }
    }

    /**
     * Brings everything that hangs on whether the show may run into line with how things are now: the engine
     * runs or waits, the microphone is open or closed, and the notification is up, and says the right thing,
     * or is gone. It is called whenever one of the things it looks at has changed.
     */
    private fun settle() {
        canNotify = ShowNotification.canShow(app)
        val engine = activeEngine
        if (engine == null) {
            microphone.stop()
            ShowRemote.nowPlaying.value = null
            return
        }
        val config = engine.config
        val notify = canNotify && !notificationDismissed
        val mayRun = showMayRun(
            onScreen = !inBackground,
            notificationShowing = notify && ShowRemote.keptAlive.value,
            listens = config.listens,
        )
        if (mayRun) engine.resume() else engine.pause()

        if (config.listens && !inBackground) {
            if (!microphone.start()) {
                stopShow()
                errorMessage = L10n.showMicrophoneUnavailable
                return
            }
        } else {
            microphone.stop()
        }

        ShowRemote.nowPlaying.value = if (notify) describe(engine) else null
        if (notify && !ShowRemote.keptAlive.value && !inBackground) ShowService.start(app)
    }

    private fun describe(engine: ShowEngine) = NowPlaying(
        showId = engine.config.id,
        showName = engine.config.name,
        roomName = if (demo) null else selectedGroup?.name,
        lightCount = engine.count,
        paused = engine.isPaused,
        startedAtMs = startedAtMs,
    )

    private fun onCommandFailed(command: HueCommand, error: Throwable) {
        output?.forget(command)
        if (error is HueException.Unauthorized || error is HueException.CertificateChanged) {
            if (activeShowId != null) stopShow(restore = false)
            report(error)
            return
        }
        failureStreak += 1
        if (failureStreak >= MAX_FAILURES) {
            failureStreak = 0
            if (activeShowId != null) {
                stopShow(restore = false)
                errorMessage = L10n.errorBridgeLost
            } else {
                errorMessage = L10n.hueErrorUnreachable
            }
        }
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
     * The app's last screen is gone, for example because the app was swiped away: the show ends as Stop would
     * end it. [viewModelScope] is already cancelled here; the commands that put the lights back go out on
     * [sendScope], which is closed once they have.
     */
    override fun onCleared() {
        stopShow()
        ShowRemote.detach(this)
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

    override val nowPlaying: NowPlaying? get() = activeEngine?.let { describe(it) }

    override fun brightnessOf(showId: String): Double = tuningFor(showId).brightness

    override fun changeBrightness(showId: String, brightness: Double) {
        setBrightness(showId, brightness)
        saveTuning(showId)
    }

    /**
     * Starts a show for an assistant. That is possible while the app is on screen, or while another show is
     * already playing behind other apps and this one can take its place. In every other case nothing is
     * started and the answer says so: the system does not let an app begin work of this kind from the
     * background, and a show nobody can see or stop must not start.
     */
    override suspend fun play(showId: String): PlayOutcome {
        val config = showFor(showId) ?: return PlayOutcome.Failed(null)
        if (phase != Phase.READY) return PlayOutcome.NotSetUp
        val runsBehind = !config.listens && ShowRemote.keptAlive.value && !notificationDismissed &&
            ShowNotification.canShow(app)
        if (inBackground && !runsBehind) return PlayOutcome.NeedsAppOnScreen
        if (config.listens && !microphone.isAllowed) return PlayOutcome.NeedsMicrophone

        // Right after the app has started, the lights are still being fetched.
        withTimeoutOrNull(MAX_REFRESH_WAIT_MS) {
            while (refreshing) delay(DRAIN_POLL_MS)
        }
        startShow(config)
        startJob?.join()
        return if (activeShowId == config.id) {
            PlayOutcome.Started
        } else {
            PlayOutcome.Failed(errorMessage)
        }
    }

    override fun stop(): Boolean {
        if (activeShowId == null && !starting) return false
        stopShow()
        return true
    }

    override fun onNotificationDismissed() {
        notificationDismissed = true
        settle()
    }

    override fun onKeepAliveChanged() {
        settle()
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

        fun lightCount(count: Int): String = L10n.countLights(count)
    }
}
