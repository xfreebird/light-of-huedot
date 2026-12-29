package com.lightofdot.app

import android.Manifest
import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.lightofdot.app.assistant.ShowShortcuts
import com.lightofdot.app.core.Appearance
import com.lightofdot.app.core.OnScreen
import com.lightofdot.app.core.Shortcut
import com.lightofdot.app.core.ShortcutRules
import com.lightofdot.app.data.BridgeKeys
import com.lightofdot.app.data.KnownBridge
import com.lightofdot.app.data.SecretStore
import com.lightofdot.app.data.SoundFiles
import com.lightofdot.app.data.StartState
import com.lightofdot.app.data.Storage
import com.lightofdot.app.hue.BridgeQueues
import com.lightofdot.app.hue.BridgeTrust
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
import com.lightofdot.app.hue.PlaceKey
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.playback.AwaitedSound
import com.lightofdot.app.playback.BridgePlaces
import com.lightofdot.app.playback.BuiltInSounds
import com.lightofdot.app.playback.CarriedPlace
import com.lightofdot.app.playback.CarriedPlaces
import com.lightofdot.app.playback.CarryingBridge
import com.lightofdot.app.playback.CommunitySounds
import com.lightofdot.app.playback.DemoPlaces
import com.lightofdot.app.playback.Handover
import com.lightofdot.app.playback.LivePlayer
import com.lightofdot.app.playback.NotificationContent
import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.playback.PlaceFound
import com.lightofdot.app.playback.PlaceInfo
import com.lightofdot.app.playback.PlaceList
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
import com.lightofdot.app.playback.SoundSetting
import com.lightofdot.app.playback.SoundState
import com.lightofdot.app.playback.SoundStatus
import com.lightofdot.app.playback.WebSoundFetcher
import com.lightofdot.app.playback.describe
import com.lightofdot.app.playback.find
import com.lightofdot.app.playback.named
import com.lightofdot.app.playback.showMayRun
import com.lightofdot.app.shows.CommunitySound
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.ShareLink
import com.lightofdot.app.shows.SharedShow
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowTuning
import com.lightofdot.app.sound.Microphone
import com.lightofdot.app.ui.StillPictures
import com.lightofdot.app.widget.WidgetFacts
import com.lightofdot.app.widget.WidgetMemory
import com.lightofdot.app.widget.WidgetPlace
import com.lightofdot.app.widget.Widgets
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.firstOrNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Whether the app still needs a bridge (or demo mode), or is ready to play shows. */
enum class Phase { CONNECT, READY }

/** Screens stacked on top of the root screen of the current [Phase]. */
sealed interface Screen {
    data object Pairing : Screen
    data object Settings : Screen

    /** The search for one more bridge, opened from Settings. */
    data object AddBridge : Screen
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
 *
 * A show goes on without the app (spec/on-the-bridge.md): when the app cannot keep playing in a place, and
 * Stop was not pressed, the place is handed over to its bridge, which carries the show on by itself until the
 * app plays again or someone stops it ([Handover]). Those places are [carried].
 *
 * [AppHost] holds the one there is. Without a screen, when a widget starts a show, it is made with [onScreen]
 * false and behaves from the start as it does while the app is behind other apps.
 */
class AppViewModel(application: Application, onScreen: Boolean = true) : AndroidViewModel(application), LivePlayer {

    private val app: Application get() = getApplication()
    private val storage = Storage(application)
    private val keys = BridgeKeys(SecretStore(application), storage.formerBridgeId)
    private val discovery = HueDiscovery(application)
    private val microphone = Microphone(application)
    private val soundFiles = SoundFiles(application)

    var phase by mutableStateOf(Phase.CONNECT)
        private set
    var demo by mutableStateOf(false)
        private set
    /**
     * The bridges this device is paired with, in the order they were paired (spec/bridges.md). Each is by
     * itself: its own connection, its own queue, and its own word on whether it can be reached.
     */
    private val links = mutableStateListOf<BridgeLink>()

    /** The place that was chosen, as its key: the bridge's id with the place's id on that bridge. */
    private var chosenPlaceKey by mutableStateOf<String?>(null)

    /** A bridge is being asked for its lights and places. Refreshing asks every bridge. */
    val refreshing: Boolean
        get() = links.any { it.refreshing }

    /** Something worth showing on the home screen that is not about how a bridge is doing, or null. */
    var errorMessage by mutableStateOf<String?>(null)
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

    /**
     * The places a bridge carries a show on in by itself, in the order the shows were started. They count as
     * playing, and Stop ends them like any other.
     */
    val carried = mutableStateListOf<CarriedPlace>()

    /** A show is waiting for the bridge to say how its lights are, before it starts. */
    var starting by mutableStateOf(false)
        private set

    /** What each show keeps about its sound: the name its file had, and its volume. */
    val sounds = mutableStateMapOf<String, ShowSoundInfo>()

    /** The built-in shows whose sound is switched off (spec/show-sound.md, section 5). */
    private val soundsOff = mutableStateMapOf<String, Boolean>()

    /** How loud the sound plays that a built-in show came with, where the person changed that. */
    private val cameWithAppVolumes = mutableStateMapOf<String, Double>()

    /** "Play sounds with shows", in Settings. Off, no show makes a sound on this device. */
    var playSounds by mutableStateOf(true)
        private set

    /**
     * The sounds of community shows that are on their way from the website, or could not be fetched
     * (spec/community-sound.md), by the show's id.
     */
    val awaitedSounds = mutableStateMapOf<String, AwaitedSound>()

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

    /** "Shows go on without the app": the bridge carries a show on when the app cannot keep playing. */
    var showsGoOn by mutableStateOf(true)
        private set

    /** The bridges that could not take a show the last time one was to go on there. Settings says so. */
    private var couldNotCarry by mutableStateOf<Set<String>>(emptySet())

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

    /**
     * The sound the link named beside that show, when it is a community show that comes with one. Nothing is
     * fetched while the show waits here: only the answer "with its sound" asks the website for the file.
     */
    var incomingSound by mutableStateOf<CommunitySound?>(null)
        private set

    /** One plain message to show once, such as that a link could not be read. */
    var notice by mutableStateOf<String?>(null)
        private set

    /** The demo place the screens act on while the app is in demo mode, as its key. */
    private var demoPlaceKey by mutableStateOf<String?>(null)

    /**
     * How many bridges demo mode has: one, which is what a person sees, or two for checks and pictures
     * (spec/bridges.md, section 6). [demoGone] are the ones that were disconnected since.
     */
    private var demoBridgeCount by mutableIntStateOf(1)
    private var demoGone by mutableStateOf<Set<String>>(emptySet())

    /**
     * The shows that are playing and the lights they drive. It tells [onPlayingChanged] whenever the list of
     * playing places has changed.
     */
    private val playingPlaces: PlayingPlaces = PlayingPlaces(
        scope = viewModelScope,
        submit = { bridgeId, command -> queues.submit(bridgeId, command) },
        drop = { bridgeId, keys -> queues.drop(bridgeId, keys) },
        onChange = { onPlayingChanged() },
    )

    /**
     * What sees to it that a show goes on without the app: the scene the app keeps in each room, handing a
     * place over to its bridge, and taking it over again.
     */
    private val handover: Handover = Handover(
        places = playingPlaces,
        store = CarriedPlaces(application),
        bridge = { bridgeId -> carrying(bridgeId) },
        submit = { bridgeId, command -> queues.submit(bridgeId, command) },
        deliver = { bridgeId, command -> queues.deliver(bridgeId, command) },
        drop = { bridgeId, keys -> queues.drop(bridgeId, keys) },
        landed = { bridgeId, keys -> queues.landed(bridgeId, keys) },
        tuning = { showId -> tuningFor(showId) },
        goOn = { showsGoOn },
        nameOf = { place -> nameOf(place) },
        onAnswer = { bridgeId, took -> onBridgeAnswered(bridgeId, took) },
        onChange = { onCarriedChanged() },
        onGaveWay = { place -> onGaveWay(place) },
        marksOfThisRun = marksOfThisRun,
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
        picture = { show -> StillPictures.of(show, StillPictures.PLAYER_PX, StillPictures.PLAYER_PX) },
    )

    /** The sound the player was last told to play. */
    private var cue: SoundCue? = null

    /** Counts the sounds added to each show, so that a show's new sound is not taken for the one before. */
    private val soundVersions = HashMap<String, Int>()

    /** Fetches, checks and keeps the sound of a community show. It asks the website, and only when told to. */
    private val communitySounds = CommunitySounds(WebSoundFetcher(), soundFiles) { file -> ShowSound.canPlay(application, file) }
    private val soundFetches = HashMap<String, Job>()
    private var scanJob: Job? = null
    private var pairJob: Job? = null
    private var startJob: Job? = null
    private var inBackground = !onScreen

    /**
     * Commands go to the bridge on this scope, which outlives [viewModelScope] by a moment: when the app's
     * last screen closes, the commands that put the lights back still have to go out.
     */
    private val sendScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /**
     * Each bridge has its own queue of commands. Eight commands in a row that fail on a bridge stop the shows
     * of that bridge's places, and only those.
     */
    private val queues: BridgeQueues = BridgeQueues(
        scope = sendScope,
        onSent = { bridgeId, command -> playingPlaces.commandSent(command, bridgeId) },
        onFailed = { bridgeId, command, error -> onCommandFailed(bridgeId, command, error) },
        onOutOfReach = { bridgeId -> onBridgeOutOfReach(bridgeId) },
        limit = MAX_FAILURES,
    )

    /** The wait for the last batch of commands to go out, and a count that tells the latest wait from older ones. */
    private var lastDrain: Job? = null
    private var drainTurn = 0

    /** The user swiped the notification of what is playing away; it stays away until the next show starts. */
    private var notificationDismissed = false

    /** What this device handed over has been read. Until then no bridge is asked what became of it. */
    private var carriedKnown = false

    /**
     * The shows, by the number of their start, that a bridge would not take when the app left the screen.
     * They wait there as shows did before, and are not offered again until the app has been back.
     */
    private val notTaken = HashSet<Long>()

    /**
     * The shows, by the number of their start, that were paused and may carry on, once the app has looked
     * whether another device has started a show there in the meantime (spec/on-the-bridge.md, section 9).
     */
    private val lookingFirst = HashSet<Long>()

    /** The places are being handed over because the app's screens are going, and when that is done. */
    private var leaveJob: Job? = null
    private var askAgain: Job? = null

    /**
     * The device is shutting down or restarting. There is a moment left, and it is used to hand the places
     * over to their bridges; the system waits for the answer, for a few seconds.
     */
    private val shutdownReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            leave()
            val handingOver = leaveJob?.takeIf { it.isActive } ?: return
            val waited = goAsync()
            sendScope.launch {
                try {
                    withTimeoutOrNull(SHUTDOWN_WAIT_MS) { handingOver.join() }
                } finally {
                    waited.finish()
                }
            }
        }
    }

    init {
        ShowRemote.attach(this)
        canNotify = ShowNotification.canShow(application)
        restoreOnStop = storage.restoreOnStop
        keepAwake = storage.keepAwake
        showsGoOn = storage.showsGoOn
        appearance = storage.appearance
        // The system keeps its own note of the choice, and loses it when the app's data is restored.
        SystemAppearance.tell(application, appearance)
        customShows.addAll(storage.loadCustomShows())
        for (id in ShowCatalog.all.map { it.id } + customShows.map { it.id }) {
            storage.loadTuning(id)?.let { tunings[id] = it }
            storage.loadSound(id)?.let { sounds[id] = it }
        }
        playSounds = storage.playSounds
        for (builtIn in BuiltInSounds.all) {
            val id = builtIn.showId
            if (storage.soundOff(id)) soundsOff[id] = true
            if (sounds[id] == null) {
                storage.loadCameWithAppVolume(id).takeIf { it != ShowSoundInfo.DEFAULT_VOLUME }?.let { cameWithAppVolumes[id] = it }
            }
        }
        // A sound that was on its way when the app was closed did not arrive: its show offers to try again.
        for ((id, wanted) in storage.loadAwaitedSounds()) {
            if (customShows.any { it.id == id } && sounds[id] == null) {
                awaitedSounds[id] = AwaitedSound(wanted, fetching = false)
            } else {
                storage.removeAwaitedSound(id)
            }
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
        val known = storage.loadBridges().map { KnownBridge(it, keys.get(it.id)) }
        when (val start = StartState.from(storage.demo, known)) {
            StartState.Demo -> {
                demo = true
                phase = Phase.READY
            }
            is StartState.Ready -> {
                links.addAll(start.bridges.map { BridgeLink(it.bridge, it.key) })
                chosenPlaceKey = storage.currentPlace
                for (link in links) openSession(link)
                phase = Phase.READY
                refresh()
            }
            // Also where a restored backup lands: the shows and settings are there, the bridge keys are not.
            StartState.Connect -> {
                phase = Phase.CONNECT
                startScan()
            }
        }
        couldNotCarry = links.map { it.id }.filter { storage.couldNotCarry(it) }.toSet()
        // The system sends this one itself; no other app can.
        ContextCompat.registerReceiver(
            application,
            shutdownReceiver,
            IntentFilter(Intent.ACTION_SHUTDOWN),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        viewModelScope.launch {
            // Screens that were closed a moment ago may still be handing their places over.
            ShowRemote.leaving?.join()
            readCarried()
            takeOver()
        }
    }

    // region Places

    /**
     * The places of every paired bridge as one list, and what each of them is called (spec/bridges.md): in
     * demo mode, the places of the bridges that are not there.
     */
    val placeList: PlaceList
        get() {
            if (demo) return PlaceList(demoBridges())
            // A bridge that cannot be reached has no places for as long as that lasts. With one bridge the
            // list stays as it was last read, which is how it was before there could be several.
            val alone = links.size == 1
            return PlaceList(
                links.map { link ->
                    val known = alone || link.state == BridgeState.REACHABLE
                    BridgePlaces(link.id, link.bridge.name, if (known) link.groups else emptyList())
                },
            )
        }

    private fun demoBridges(): List<BridgePlaces> = DemoPlaces.bridges(demoBridgeCount).filter { it.id !in demoGone }

    /** Where a show can play: the rooms, zones and all-lights places of the bridges, or the places of demo mode. */
    val allPlaces: List<HueGroup>
        get() = placeList.all

    /**
     * The current place: the one chosen in the place picker, which is the one the screens act on. Play starts
     * a show there. Choosing another place never stops anything. There is one, among the places of all bridges.
     */
    val currentPlace: HueGroup?
        get() = placeList.current(if (demo) demoPlaceKey else chosenPlaceKey)

    private fun linkOf(bridgeId: String): BridgeLink? = links.firstOrNull { it.id == bridgeId }

    /** The lights of a place a show would run on, in dot order. */
    private fun lightsOf(place: HueGroup): List<HueLight> {
        val byId = linkOf(place.bridgeId)?.lights.orEmpty().associateBy { it.id }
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

    /**
     * What a place is called where it stands by itself. With several bridges it has its bridge's name with it
     * when another bridge has a place of the same name.
     */
    fun nameOf(place: HueGroup): String = placeList.nameAlone(place)

    /** A place and how many lights it has: "Office · 3 lights", in demo mode "Demo room · 6 dots". */
    fun labelOf(place: HueGroup): String = L10n.commonTwoParts(
        nameOf(place),
        if (demo) L10n.countDots(place.lightIds.size) else lightCount(place.lightIds.size),
    )

    /** Makes the place with this key ([HueGroup.key]) the current one. */
    fun choosePlace(key: String) {
        if (allPlaces.none { it.key == key }) return
        if (demo) {
            demoPlaceKey = key
        } else if (key != chosenPlaceKey) {
            chosenPlaceKey = key
            storage.currentPlace = key
        }
        Widgets.changed(app)
    }

    /** The show playing in a place, which is named by its key, or null. */
    fun sessionIn(placeKey: String?): PlaceSession? = sessions.firstOrNull { it.place.key == placeKey }

    /** The show playing in the current place, or null. */
    val sessionHere: PlaceSession?
        get() = sessionIn(currentPlace?.key)

    /** Whether the show plays anywhere, played by the app or carried on by a bridge. */
    fun isPlaying(showId: String): Boolean =
        sessions.any { it.config.id == showId } || carried.any { it.showId == showId }

    /** The show a bridge carries on in a place, which is named by its key, or null. */
    fun carriedIn(placeKey: String?): CarriedPlace? = carried.firstOrNull { it.key == placeKey }

    /** Whether anything plays anywhere: a show the app plays, or one a bridge carries on. */
    val anythingPlays: Boolean
        get() = sessions.isNotEmpty() || carried.isNotEmpty()

    /**
     * The bridges that could not take a show the last time one was to go on there, by their names, for
     * Settings. A bridge leaves the list when it takes a show, or is disconnected.
     */
    val bridgesThatCouldNotCarry: List<String>
        get() {
            if (demo) return emptyList()
            val names = placeList
            return links.filter { it.id in couldNotCarry }.map { names.bridgeName(it.id) ?: it.bridge.name }
        }

    /**
     * The paired bridges as Settings lists them, each with how it is doing. In demo mode they are the bridges
     * that are not there.
     */
    val bridges: List<BridgeStatus>
        get() {
            val names = placeList
            if (demo) {
                return demoBridges().map { bridge ->
                    BridgeStatus(
                        id = bridge.id,
                        name = names.bridgeName(bridge.id) ?: bridge.name,
                        host = null,
                        state = BridgeState.REACHABLE,
                        problem = null,
                        lightCount = bridge.places.sumOf { it.lightIds.size },
                        refreshing = false,
                    )
                }
            }
            return links.map { link ->
                BridgeStatus(
                    id = link.id,
                    name = names.bridgeName(link.id) ?: link.bridge.name,
                    host = link.bridge.host,
                    state = link.state,
                    problem = link.problem,
                    lightCount = link.lights.count { it.supportsDimming },
                    refreshing = link.refreshing,
                )
            }
        }

    /** The bridge that was paired first, or null without one. */
    val firstBridgeId: String?
        get() = links.firstOrNull()?.id

    /**
     * Whether demo mode lists its bridges in Settings, where they can be disconnected and added again: only
     * when it was started with several. Demo mode as a person sees it is one bridge, and nothing lists it.
     */
    val demoListsBridges: Boolean
        get() = demo && demoBridgeCount > 1

    /** Whether the device is paired with this bridge already, which is when it cannot be chosen for pairing. */
    fun isPaired(bridgeId: String): Boolean =
        if (demo) bridgeId !in demoGone else links.any { it.id == bridgeId && it.state != BridgeState.NEEDS_PAIRING }

    /**
     * What is wrong, for the home screen: something the app could not do, or else the first bridge that
     * cannot be reached or wants to be paired again. With several bridges the message names the bridge.
     */
    val trouble: Trouble?
        get() {
            errorMessage?.let { return Trouble(it, bridgeId = null, pairAgain = false) }
            if (demo) return null
            val link = links.firstOrNull { it.problem != null } ?: return null
            return Trouble(
                message = aboutBridge(link, link.problem.orEmpty()),
                bridgeId = link.id,
                pairAgain = link.state == BridgeState.NEEDS_PAIRING,
            )
        }

    private fun aboutBridge(link: BridgeLink, message: String): String =
        placeList.bridgeName(link.id)?.let { L10n.bridgeNamedMessage(it, message) } ?: message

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
     * request that names a place makes that place the current one; when no bridge has such a place, or
     * several have one of that name and it cannot be told which is meant, the request is refused with a
     * message, and the show plays nowhere else instead.
     */
    fun takePlayRequest(showId: String): Boolean {
        val asked = playRequest?.takeIf { it.showId == showId } ?: return false
        playRequest = null
        val named = asked.place ?: return true
        when (val found = placeInfos().find(named)) {
            is PlaceFound.One -> {
                choosePlace(found.place.id)
                return true
            }
            PlaceFound.OnSeveralBridges -> notice = L10n.intentErrorAmbiguousPlace
            PlaceFound.None -> notice = L10n.intentErrorUnknownPlace
        }
        return false
    }

    /** The screens that are open, as a shortcut sees them. */
    private fun onScreen(): List<OnScreen> = stack.map {
        when (it) {
            is Screen.Editor -> OnScreen.EDITOR
            Screen.Settings -> OnScreen.SETTINGS
            Screen.Pairing, Screen.AddBridge -> OnScreen.BRIDGE
            is Screen.Show -> OnScreen.SHOWS
        }
    }

    /**
     * Does what a keyboard shortcut stands for (spec/keyboard.md), where the app is now. Returns whether it
     * did anything. Before a bridge is paired there are no shows, and no shortcut does anything.
     */
    fun press(shortcut: Shortcut): Boolean {
        if (phase != Phase.READY) return false
        return when (shortcut) {
            Shortcut.SETTINGS -> ShortcutRules.opensSettings(onScreen()).also { if (it) open(Screen.Settings) }
            Shortcut.NEW_SHOW -> ShortcutRules.startsNewShow(onScreen()).also { if (it) openEditor(null) }
            Shortcut.PLAY_OR_STOP -> {
                val showId = (stack.lastOrNull() as? Screen.Show)?.showId ?: return false
                val here = currentPlace?.key
                when {
                    // It plays here, by the app or carried on by the bridge: the shortcut is Stop.
                    sessionHere?.config?.id == showId || carriedIn(here)?.showId == showId -> stopShow()
                    // As if Play had been pressed: the show's screen takes it up and asks what Play asks.
                    targetCount > 0 && !starting -> {
                        playRequest = PlayRequest(showId)
                        true
                    }
                    else -> false
                }
            }
            Shortcut.STOP_ALL -> (sessions.isNotEmpty() || carried.isNotEmpty()).also { if (it) stopAll() }
        }
    }

    /** Leaves the top screen. Returns false when there was nothing to leave. */
    fun back(): Boolean {
        if (stack.isEmpty()) return false
        val left = stack.removeAt(stack.lastIndex)
        if (left is Screen.Pairing) cancelPairing()
        if (left is Screen.AddBridge) scanJob?.cancel()
        if (left is Screen.Editor) forgetDraft()
        return true
    }

    // endregion

    // region Finding and pairing a bridge

    fun startScan() {
        scanJob?.cancel()
        discovered.clear()
        if (demo) {
            // Demo mode's bridges are not there, so there is no network to search: they are what is found.
            for (bridge in DemoPlaces.bridges(demoBridgeCount)) {
                discovered.add(DiscoveredBridge(id = bridge.id, host = "", name = bridge.name, modelId = null))
            }
            scanning = false
            return
        }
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

    /** "Add a bridge", in Settings: the same search as at the start, and the same way to enter an address. */
    fun openAddBridge() {
        open(Screen.AddBridge)
        startScan()
    }

    /**
     * Checks a typed address. Returns null and moves on to pairing when a bridge answers there, or a message
     * saying what went wrong. A bridge that is paired already is shown in the list as paired, and nothing
     * more happens.
     */
    suspend fun connectManually(address: String): String? {
        // Demo mode never talks to the network.
        if (demo) return L10n.connectNoBridgeAtAddress
        return try {
            val found = discovery.probe(address)
            if (discovered.none { it.id == found.id }) discovered.add(found)
            if (!isPaired(found.id)) beginPairing(found)
            null
        } catch (e: HueException) {
            if (e is HueException.Api) e.message else L10n.connectNoBridgeAtAddress
        }
    }

    fun beginPairing(target: DiscoveredBridge) {
        if (isPaired(target.id)) return
        if (demo) {
            // A demo bridge that was disconnected is simply back: there is nothing to pair with.
            demoGone = demoGone - target.id
            stack.removeAll { it is Screen.AddBridge }
            return
        }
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

    /**
     * Pairs again with a bridge that no longer accepts the app. With several bridges that is done where the
     * bridge is, and the others are left alone; with one it leads back to the start, as before.
     */
    fun pairAgain(bridgeId: String) {
        val link = linkOf(bridgeId) ?: return
        if (links.size == 1) {
            disconnectBridge(bridgeId)
        } else {
            beginPairing(DiscoveredBridge(link.id, link.bridge.host, link.bridge.name, modelId = null))
        }
    }

    private fun cancelPairing() {
        pairJob?.cancel()
        pairJob = null
        pairState = PairState.Idle
        pairTarget = null
    }

    /**
     * The bridge gave the app a key. A bridge that is new to this device goes to the end of the list; one
     * that was paired before keeps its place in it.
     */
    private fun finishPairing(target: DiscoveredBridge, key: String, fingerprint: String) {
        if (!keys.put(target.id, key)) {
            pairState = PairState.Failed(L10n.pairKeyNotStored)
            return
        }
        val paired = PairedBridge(
            id = target.id,
            host = target.host,
            name = target.name ?: L10n.hueBridge,
            fingerprint = fingerprint,
        )
        val link = BridgeLink(paired, key)
        val known = links.indexOfFirst { it.id == paired.id }
        if (known >= 0) links[known] = link else links.add(link)
        storage.saveBridges(links.map { it.bridge })
        storage.demo = false
        scanJob?.cancel()
        val wasDemo = demo
        demo = false
        errorMessage = null
        openSession(link)
        Widgets.changed(app)
        // What demo mode remembered ended with it; what this device handed over on its bridges counts again.
        if (wasDemo) readCarried()
        pairState = PairState.Idle
        pairTarget = null
        if (phase == Phase.CONNECT) {
            clearStack()
            phase = Phase.READY
        } else {
            // Added from Settings, or paired again: back to where that was asked for.
            stack.removeAll { it is Screen.Pairing || it is Screen.AddBridge }
        }
        refresh(link)
    }

    /**
     * Disconnects one bridge: its key is removed from this device and the shows of its places stop, and only
     * those. If the current place was one of its places, the first place of the first bridge that is left
     * becomes the current place. Disconnecting the last bridge leads back to the start.
     */
    fun disconnectBridge(bridgeId: String) {
        if (demo) {
            disconnectDemoBridge(bridgeId)
            return
        }
        val link = linkOf(bridgeId) ?: return
        for (key in handover.leavingPlaces) {
            if (PlaceKey.bridgeOf(key) == bridgeId) handover.giveUp(key, still = !restoreOnStop)
        }
        // What the bridge carries on ends with what the app plays there.
        val stopped = playingPlaces.stopBridge(bridgeId, restoreOnStop) + handover.stopBridge(bridgeId, restoreOnStop)
        // The bridge's queue is left to finish putting the lights back; it is just no longer ours.
        val last = queues.close(bridgeId)
        val client = link.api
        if (client != null && last != null) {
            // The app's scenes on the bridge go with it, after the lights have been told to stop drifting.
            sendScope.launch {
                ShowRemote.whileWorking {
                    handover.deleteScenes(scenes = { client.fetchScenes() }, send = { last.submit(it) })
                    withTimeoutOrNull(MAX_DRAIN_MS) {
                        while (!last.isIdle) delay(DRAIN_POLL_MS)
                    }
                }
            }
        }
        if (stopped > 0) holdUntilSent()
        storage.setCouldNotCarry(bridgeId, false)
        couldNotCarry = couldNotCarry - bridgeId
        keys.remove(bridgeId)
        links.remove(link)
        storage.saveBridges(links.map { it.bridge })
        if (links.isEmpty()) {
            scanJob?.cancel()
            chosenPlaceKey = null
            storage.currentPlace = null
            errorMessage = null
            clearStack()
            phase = Phase.CONNECT
            startScan()
        } else if (chosenPlaceKey?.let { PlaceKey.bridgeOf(it) } == bridgeId) {
            chooseFirstPlace()
        }
        Widgets.changed(app)
    }

    private fun disconnectDemoBridge(bridgeId: String) {
        if (demoBridges().none { it.id == bridgeId }) return
        playingPlaces.stopBridge(bridgeId, restore = false)
        handover.stopBridge(bridgeId, restore = false)
        demoGone = demoGone + bridgeId
        if (demoBridges().isEmpty()) {
            leaveDemo()
        } else if (demoPlaceKey?.let { PlaceKey.bridgeOf(it) } == bridgeId) {
            demoPlaceKey = placeList.first()?.key
        }
    }

    /** The first place of the first bridge that has any becomes the current place. */
    private fun chooseFirstPlace() {
        val first = placeList.first()?.key
        chosenPlaceKey = first
        storage.currentPlace = first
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
        readCarried()
    }

    /**
     * For checks and pictures: demo mode with [count] bridges that are not there, which is how everything
     * about several bridges can be seen without them (spec/bridges.md, section 6). It is for this run of the
     * app only, and nothing about it is kept. A device that is paired with a bridge is left as it is.
     */
    fun showDemoBridges(count: Int) {
        if (!demo && links.isNotEmpty()) return
        if (sessions.isNotEmpty()) return
        demoBridgeCount = count.coerceIn(1, DemoPlaces.MAX_BRIDGES)
        demoGone = emptySet()
        demoPlaceKey = null
        if (!demo) {
            scanJob?.cancel()
            cancelPairing()
            demo = true
            clearStack()
            phase = Phase.READY
            readCarried()
        }
    }

    fun leaveDemo() {
        stopAll()
        demo = false
        storage.demo = false
        demoBridgeCount = 1
        demoGone = emptySet()
        demoPlaceKey = null
        clearStack()
        readCarried()
        if (links.any { it.key != null }) {
            phase = Phase.READY
            refresh()
        } else {
            phase = Phase.CONNECT
            startScan()
        }
    }

    // endregion

    // region Lights and rooms

    /** Asks every bridge for its lights and places. Each answers for itself, and is marked for itself. */
    fun refresh() {
        if (demo) return
        for (link in links.toList()) refresh(link)
    }

    private fun refresh(link: BridgeLink) {
        if (link.refreshing || link.key == null) return
        link.refreshing = true
        viewModelScope.launch {
            try {
                try {
                    load(link)
                } catch (e: HueException.Unreachable) {
                    // The router may have given the bridge a new address: look for it by its id.
                    if (!relocate(link)) throw e
                    load(link)
                }
                errorMessage = null
            } catch (e: HueException) {
                report(link, e)
            } finally {
                link.refreshing = false
            }
        }
    }

    private suspend fun load(link: BridgeLink) {
        val client = link.api ?: return
        val freshLights = client.fetchLights()
        val freshGroups = client.fetchGroups(freshLights).map { it.copy(bridgeId = link.id) }
        // The bridge was disconnected, or paired again, while it was answering.
        if (link.api !== client || link !in links) return
        link.lights = freshLights
        link.groups = freshGroups
        link.state = BridgeState.REACHABLE
        link.problem = null
        readName(link, client)
        keepAPlaceChosen(link)
        Widgets.changed(app)
        // It answers: now it can say what became of the places it carried on.
        takeOver(link)
    }

    /** The name of a bridge is the name the bridge gives itself, read again whenever the app connects to it. */
    private suspend fun readName(link: BridgeLink, client: HueApi) {
        val name = try {
            client.fetchConfig().name
        } catch (e: HueException) {
            return
        }
        if (name.isBlank() || name == link.bridge.name || link !in links) return
        link.bridge = link.bridge.copy(name = name)
        storage.saveBridges(links.map { it.bridge })
    }

    /**
     * Sees to it that a place is chosen: when none was, when the bridge that just answered no longer has the
     * one that was, or when its bridge is no longer paired, the first place of the first bridge that has
     * any is. A place on a bridge that cannot be reached at the moment stays chosen.
     */
    private fun keepAPlaceChosen(answered: BridgeLink) {
        val chosen = chosenPlaceKey
        val bridgeId = chosen?.let { PlaceKey.bridgeOf(it) }
        val stillThere = when {
            chosen == null -> false
            bridgeId == answered.id -> answered.groups.any { it.key == chosen }
            else -> links.any { it.id == bridgeId }
        }
        if (!stillThere) chooseFirstPlace()
    }

    private suspend fun relocate(link: BridgeLink): Boolean {
        val current = link.bridge
        val found = withTimeoutOrNull(RELOCATE_MS) {
            discovery.search().firstOrNull { it.id == current.id }
        } ?: return false
        if (found.host == current.host || link !in links) return false
        link.bridge = current.copy(host = found.host)
        storage.saveBridges(links.map { it.bridge })
        // The pinned certificate still has to match at the new address.
        openSession(link)
        return true
    }

    /** Opens a bridge's own connection and its own queue of commands. */
    private fun openSession(link: BridgeLink) {
        val key = link.key ?: return
        val client = HueApi(HttpsTransport(link.bridge.host, BridgeTrust(link.bridge.fingerprint)), key)
        link.api = client
        queues.open(link.id) { command -> client.send(command) }
        // What was waiting to put lights back went with the old queue.
        playingPlaces.records(link.id).forgetLeaving()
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
        Widgets.changed(app)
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
        Widgets.changed(app)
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
            incomingSound = null
            openShow(existing.id)
            notice = L10n.importAlready
        } else {
            incomingShow = shared
            // Read from the link and shown. Nothing is asked of the website here.
            incomingSound = ShareLink.soundIn(text)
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
    fun addIncomingShow(withSound: Boolean = false) {
        val shared = incomingShow ?: return
        val itsSound = incomingSound.takeIf { withSound }
        incomingShow = null
        incomingSound = null
        // A new id made here: a link never replaces a show.
        val added = shared.toCustomShow(CustomShow.ID_PREFIX + UUID.randomUUID(), CustomShow.DEFAULT_NAME)
        saveCustomShow(added)
        // The show is there first, and can be played while its sound is on the way.
        if (itsSound != null) fetchSound(added.id, itsSound)
        if (!openShow(added.id)) notice = L10n.importNote
    }

    fun dismissIncomingShow() {
        incomingShow = null
        incomingSound = null
    }

    /**
     * Fetches the sound a community show comes with, from the website, because the person chose to have it
     * (spec/community-sound.md, section 4). When it has arrived and is the file the link named, it is the
     * show's sound as if the person had picked it. When not, the show stays without one, and its screen
     * offers to try again or to leave it; that offer is remembered on this device until one is chosen.
     */
    private fun fetchSound(showId: String, wanted: CommunitySound) {
        storage.saveAwaitedSound(showId, wanted)
        awaitedSounds[showId] = AwaitedSound(wanted, fetching = true)
        soundFetches.remove(showId)?.cancel()
        soundFetches[showId] = viewModelScope.launch {
            val arrived = communitySounds.fetch(showId, wanted)
            soundFetches.remove(showId)
            if (!arrived) {
                awaitedSounds[showId] = AwaitedSound(wanted, fetching = false)
                return@launch
            }
            awaitedSounds.remove(showId)
            storage.removeAwaitedSound(showId)
            // Under the name the link gave the file, at full volume.
            val info = ShowSoundInfo(wanted.file, ShowSoundInfo.DEFAULT_VOLUME)
            sounds[showId] = info
            storage.saveSound(showId, info)
            soundVersions[showId] = (soundVersions[showId] ?: 0) + 1
            sound.forgive(showId)
            refreshMissingSounds()
            // If the show is playing, it is as if the sound had just been added.
            if (sessions.isNotEmpty()) settle()
        }
    }

    /** "Try again", under a sound that could not be fetched. */
    fun fetchSoundAgain(showId: String) {
        val awaited = awaitedSounds[showId] ?: return
        if (!awaited.fetching) fetchSound(showId, awaited.sound)
    }

    /** "Leave it": the person does not want the sound after all. The show stays, without one. */
    fun leaveSound(showId: String) {
        forgetAwaitedSound(showId)
    }

    /**
     * The sound that was to be fetched for [showId] is no longer wanted. A fetch that is under way is broken
     * off; the returned job is done when nothing of it is left, and is null when there was none.
     */
    private fun forgetAwaitedSound(showId: String): Job? {
        awaitedSounds.remove(showId)
        storage.removeAwaitedSound(showId)
        val fetching = soundFetches.remove(showId) ?: return null
        fetching.cancel()
        return viewModelScope.launch {
            fetching.join()
            // Broken off at the last moment, it may have kept its file without anyone knowing of it.
            if (sounds[showId] == null) soundFiles.delete(showId)
        }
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
                makeWayFor(dots)
                val request = PlayingPlaces.Start(dots, config, tuning, lights = null, restore = false, soundSource = listening)
                playingPlaces.start(request)?.let { rememberPlayed(config) }
            }
            return
        }

        if (links.isEmpty()) return
        // A show plays on the bridge of its place, over that bridge's own connection.
        val link = place?.let { linkOf(it.bridgeId) }
        val client = link?.api
        val targets = place?.let { lightsOf(it) }.orEmpty()
        if (place == null || link == null || client == null || targets.isEmpty()) {
            errorMessage = L10n.errorNoPlayableLights
            return
        }

        starting = true
        aboutToStart(config)
        startJob = viewModelScope.launch {
            try {
                queues.startAfresh(link.id)
                // A place a bridge carries on counts as playing: it makes way like any other.
                val drifting = makeWayFor(place)
                val request = PlayingPlaces.Start(
                    place = place,
                    config = config,
                    tuning = tuning,
                    lights = targets,
                    restore = restoreOnStop,
                    // How the lights are before the first show touches them, to put them back afterwards.
                    fetch = {
                        val fresh = client.fetchLights()
                        if (link.api === client) link.lights = fresh
                        fresh
                    },
                    soundSource = listening,
                    drifting = drifting,
                )
                val session = playingPlaces.start(request)
                if (session != null) {
                    errorMessage = null
                    // Whatever was wrong with the bridge before, it has just taken a show.
                    link.problem = null
                    if (link.state != BridgeState.NEEDS_PAIRING) link.state = BridgeState.REACHABLE
                    rememberPlayed(config)
                    // Its first changes are on their way; now the show is put into the scene of the place.
                    handover.started(session, targets, sendScope)
                }
            } catch (e: HueException) {
                report(link, e)
            } finally {
                starting = false
            }
        }
    }

    /** What a new show does to the rest, before it is there: the notification is back, and so is its sound. */
    private fun aboutToStart(config: ShowConfig) {
        notificationDismissed = false
        microphoneBlocked = false
        if (soundSetting(config.id).heard(playSounds)) {
            sound.forgive(config.id)
            sound.wake()
            refreshMissingSounds()
        }
    }

    /**
     * Whatever a bridge has to do with [place] makes way for the show that starts there: a place it carries
     * on, and a place that was on its way to it. Returns whether lights of [place] may be drifting.
     */
    private suspend fun makeWayFor(place: HueGroup): Boolean {
        var drifting = false
        for (session in playingPlaces.sessions) {
            if (session.place.key != place.key && !session.place.sharesLightsWith(place)) continue
            if (handover.giveUp(session.place.key, still = !restoreOnStop)) drifting = true
        }
        return handover.makeWay(place, restoreOnStop) || drifting
    }

    /** Keeps the shortcuts under the app's icon on the shows played most recently. */
    private fun rememberPlayed(config: ShowConfig) {
        val recent = ShowShortcuts.recentAfter(storage.recentShowIds, config.id)
        storage.recentShowIds = recent
        ShowShortcuts.played(app, recent.mapNotNull { showFor(it) })
    }

    /**
     * Ends the show of one place, the current place unless another is named by its key, and, when asked, puts
     * its lights back the way they were. It ends the show whoever plays it, the app or the bridge that
     * carries it on. The shows of the other places play on. Returns false when none played there.
     */
    fun stopShow(placeKey: String? = currentPlace?.key, restore: Boolean = restoreOnStop): Boolean {
        if (placeKey == null) return false
        // Stop was pressed while the place was on its way to the bridge: it is the app's to stop.
        handover.giveUp(placeKey, still = !restore)
        val stopped = playingPlaces.stop(placeKey, restore) || handover.stop(placeKey, restore, sendScope) > 0
        if (!stopped) return false
        holdUntilSent()
        return true
    }

    /** Ends every show, on every bridge, whoever plays it: "Stop all". Returns how many there were. */
    fun stopAll(restore: Boolean = restoreOnStop): Int {
        val stopped = stopPlaying(restore) + handover.stop(null, restore, sendScope)
        if (stopped > 0) holdUntilSent()
        return stopped
    }

    /** Ends every show the app plays, and leaves what the bridges carry on. Returns how many there were. */
    private fun stopPlaying(restore: Boolean): Int {
        for (key in handover.leavingPlaces) handover.giveUp(key, still = !restore)
        return playingPlaces.stopAll(restore)
    }

    private fun stopEverywhere(showId: String) {
        for (session in playingPlaces.sessions) if (session.config.id == showId) stopShow(session.place.key)
        for (place in handover.carriedPlaces) if (place.showId == showId) stopShow(place.key)
    }

    /**
     * Lets a show carry on that the person paused from the controls of its sound, which is the one way to
     * pause one. Its sound goes on from where it was.
     */
    fun carryOn(placeKey: String) {
        if (cue?.placeId == placeKey) sound.wake()
        playingPlaces.pauseByUser(placeKey, paused = false)
    }

    /**
     * Keeps the app alive, through the service, until what is queued for the bridges has gone out. Without it
     * a show stopped from its notification could leave the lights as they were at that moment, because the
     * system may put an app that has nothing left to show to sleep at once.
     */
    private fun holdUntilSent() {
        if (queues.isIdle) return
        val turn = ++drainTurn
        ShowRemote.sending.value = true
        lastDrain = sendScope.launch {
            withTimeoutOrNull(MAX_DRAIN_MS) {
                while (!queues.isIdle) delay(DRAIN_POLL_MS)
            }
            if (turn == drainTurn) ShowRemote.sending.value = false
        }
    }

    /** The list of playing places changed: the screens hear of it, and everything that hangs on it settles. */
    private fun onPlayingChanged() {
        val now = playingPlaces.sessions
        sessions.clear()
        sessions.addAll(now)
        handover.playingChanged()
        notTaken.retainAll(now.map { it.order }.toSet())
        settle()
    }

    /** The list of places a bridge carries on changed. */
    private fun onCarriedChanged() {
        carried.clear()
        // What demo mode remembered is not carried by anyone: it plays again in a moment.
        carried.addAll(handover.carriedPlaces.filter { !it.demo })
        settle()
    }

    /**
     * Brings everything that hangs on whether the shows may run into line with how things are now: each
     * engine runs or waits, a place the app can no longer play in goes to its bridge, the microphone is open
     * or closed, the one sound that is heard is the right one, and the notification is up, and says the
     * right thing, or is gone. It is called whenever one of the things it looks at has changed.
     */
    private fun settle() {
        Widgets.changed(app)
        canNotify = ShowNotification.canShow(app)
        val all = playingPlaces.sessions
        val notify = canNotify && !notificationDismissed
        // What a bridge carries on is told like what the app plays. Demo mode has no bridge: a place it
        // remembered is one that plays again in a moment.
        val onBridge = handover.carriedPlaces.filter { !it.demo }.map { it.describe(showFor(it.showId)?.name) }
        if (all.isEmpty()) {
            microphone.stop()
            follow(null, null)
            ShowRemote.nowPlaying.value = null
            // Only bridges play: the app keeps no service for that, and the notification is one of its own.
            if (isTheOneThatPlays) {
                ShowNotification.showCarried(app, if (notify && onBridge.isNotEmpty()) PlayingStatus(onBridge) else null)
            }
            return
        }
        for (session in all) {
            // Its lights are the bridge's in a moment: nothing more is said to them from here.
            if (handover.isLeaving(session.place.key)) {
                session.engine.pause()
                continue
            }
            if (mayRun(session)) {
                // One that waited may have lost its lights to another device meanwhile.
                if (session.engine.isPaused) carryOnAfterALook(session)
            } else {
                session.engine.pause()
                // The app cannot keep playing here, and nobody pressed Stop: the show goes on without it.
                if (inBackground) handOver(session)
            }
        }
        // A show that waits sends nothing, so the others have the bridge to themselves meanwhile.
        playingPlaces.shareTheBudget()

        // Every show that listens follows the same microphone.
        val listening = all.filter { it.config.listens }
        if (listening.isNotEmpty() && !inBackground) {
            if (!microphone.start()) {
                // Each stop settles again, so there is nothing left to do here afterwards.
                for (session in listening) stopShow(session.place.key)
                errorMessage = L10n.showMicrophoneUnavailable
                return
            }
        } else {
            microphone.stop()
        }

        val heard = soundCue(all)
        val status = PlayingStatus(
            places = (all.map { describe(it) } + onBridge).sortedBy { it.startedAtMs },
            sound = heard?.let { SoundStatus(placeId = it.placeId, sounding = it.playing && sound.free) },
        )
        follow(heard, status)
        if (!isTheOneThatPlays) return
        ShowRemote.nowPlaying.value = if (notify) status else null
        // While the service's notification is up it lists what the bridges carry on as well.
        val listed = notify && ShowRemote.keptAlive.value
        ShowNotification.showCarried(app, if (notify && !listed && onBridge.isNotEmpty()) PlayingStatus(onBridge) else null)
        if (notify && !ShowRemote.keptAlive.value && !inBackground && leaveJob?.isActive != true) ShowService.start(app)
    }

    /** Whether the app can and may play the show of a place as things are now. */
    private fun mayRun(session: PlaceSession): Boolean = !session.pausedByUser && showMayRun(
        onScreen = !inBackground,
        notificationShowing = canNotify && !notificationDismissed && ShowRemote.keptAlive.value,
        listens = session.config.listens,
    )

    /**
     * A show that waited carries on, unless another device has started one in its place since: the app looks
     * at the bridge's scenes first (spec/on-the-bridge.md, section 9), and holds the show until the bridge has
     * answered or the look has failed. In demo mode there is nothing to look at.
     */
    private fun carryOnAfterALook(session: PlaceSession) {
        if (demo) {
            session.engine.resume()
            return
        }
        if (!lookingFirst.add(session.order)) return
        // Posted, not at once: whoever called is in the middle of settling.
        viewModelScope.launch(Dispatchers.Main) {
            handover.look(session.place.bridgeId)
            lookingFirst -= session.order
            val now = playingPlaces.sessionIn(session.place.key)?.takeIf { it.order == session.order } ?: return@launch
            if (!mayRun(now) || handover.isLeaving(now.place.key)) return@launch
            now.engine.resume()
            settle()
        }
    }

    /**
     * Another device started a show in a place, and the app's own has ended there. It is said once: on the
     * screen, or, while the app is not on it, in a notification of its own.
     */
    private fun onGaveWay(place: HueGroup) {
        val line = L10n.playingGaveWay(nameOf(place))
        if (inBackground && ShowNotification.canShow(app)) {
            ShowNotification.showGaveWay(app, place.key, line)
        } else {
            // Two places can give way at the same look.
            notice = listOfNotNull(notice, line).joinToString("\n")
        }
    }

    /**
     * False once other screens of the app have taken over while these, which were closed, still hand their
     * places over: what the system is told about what plays is theirs to say from then on.
     */
    private val isTheOneThatPlays: Boolean
        get() = ShowRemote.live.let { it == null || it === this }

    /**
     * The app cannot keep playing in a place: its bridge is asked to carry the show on. Nothing happens for
     * a show that cannot be handed over (one that follows sound, one the person paused), in demo mode, which
     * has no bridge, or when shows are not to go on without the app: such a show waits, as before.
     */
    private fun handOver(session: PlaceSession) {
        if (demo || session.order in notTaken) return
        if (!handover.canHandOver(session) || handover.isLeaving(session.place.key)) return
        val lights = lightsOf(session.place)
        sendScope.launch {
            ShowRemote.whileWorking {
                if (!handover.handOver(session, lights, restoreOnStop)) notTaken += session.order
            }
        }
    }

    /** A bridge took a show, or could not: Settings says which bridge could not, until it takes one. */
    private fun onBridgeAnswered(bridgeId: String, took: Boolean) {
        if (linkOf(bridgeId) == null) return
        storage.setCouldNotCarry(bridgeId, !took)
        couldNotCarry = if (took) couldNotCarry - bridgeId else couldNotCarry + bridgeId
    }

    /** What the hand-over asks of one bridge. */
    private fun carrying(bridgeId: String): CarryingBridge? {
        val link = linkOf(bridgeId) ?: return null
        val client = link.api ?: return null
        return object : CarryingBridge {
            override val rooms: List<HueGroup> get() = link.groups.filter { it.kind == GroupKind.ROOM }

            override suspend fun scenes() = client.fetchScenes()

            override suspend fun lights(): List<HueLight> {
                val fresh = client.fetchLights()
                if (link.api === client) link.lights = fresh
                return fresh
            }
        }
    }

    // region Taking over what a bridge carried on

    /** Reads what this device handed over, for the bridges it is paired with or for demo mode. */
    private fun readCarried() {
        handover.load(demo, links.map { it.id })
        carriedKnown = true
    }

    /**
     * The app runs, and asks every bridge that carries a show on what became of it (spec/on-the-bridge.md,
     * section 5). In demo mode there is nobody to ask: what played when the app was left plays again.
     */
    private fun takeOver() {
        if (!carriedKnown || inBackground) return
        if (demo) {
            if (handover.carriedPlaces.isNotEmpty()) viewModelScope.launch { handover.takeOverDemo { resume(it) } }
            return
        }
        for (link in links.toList()) takeOver(link)
    }

    private fun takeOver(link: BridgeLink) {
        if (!carriedKnown || inBackground || demo || leaveJob?.isActive == true) return
        if (handover.carriedPlaces.none { it.place.bridgeId == link.id }) return
        // Only pairing again helps there; until then its places stay as they are.
        if (link.key == null || link.state == BridgeState.NEEDS_PAIRING) return
        if (link.state != BridgeState.REACHABLE) {
            // It did not answer when it was last asked. It is asked for its lights and places, and when it
            // has answered, for this.
            refresh(link)
            askAgainLater()
            return
        }
        viewModelScope.launch {
            if (!handover.takeOver(link.id) { resume(it) }) askAgainLater()
        }
    }

    /** A bridge that carries a show on could not be reached: it is asked again while the app is on screen. */
    private fun askAgainLater() {
        if (askAgain?.isActive == true) return
        askAgain = viewModelScope.launch {
            delay(ASK_AGAIN_MS)
            askAgain = null
            takeOver()
        }
    }

    /**
     * The show of a place a bridge carried on is still playing: the app plays it again as it is written,
     * from its beginning, and it counts as having played all along. Its lights are remembered as they were
     * before the show, not as they are now, in the middle of their drift. Returns false when the show or
     * the place is gone.
     */
    private suspend fun resume(carried: CarriedPlace): Boolean {
        val config = showFor(carried.showId) ?: return false
        val place = placeList.place(carried.key) ?: return false
        val tuning = tuningFor(config.id)
        if (carried.demo) {
            if (!demo) return false
            val request = PlayingPlaces.Start(place, config, tuning, lights = null, restore = false, startedAtMs = carried.startedAtMs)
            return playingPlaces.start(request) != null
        }
        val link = linkOf(place.bridgeId) ?: return false
        val client = link.api ?: return false
        val targets = lightsOf(place)
        if (targets.isEmpty()) return false
        // Its sound plays again as at any start.
        aboutToStart(config)
        queues.startAfresh(link.id)
        val request = PlayingPlaces.Start(
            place = place,
            config = config,
            tuning = tuning,
            lights = targets,
            restore = restoreOnStop,
            // Only for a light the place has gained since.
            fetch = {
                val fresh = client.fetchLights()
                if (link.api === client) link.lights = fresh
                fresh
            },
            before = carried.lights,
            startedAtMs = carried.startedAtMs,
            drifting = true,
        )
        val session = playingPlaces.start(request) ?: return false
        handover.started(session, targets, sendScope)
        return true
    }

    // endregion

    private fun describe(session: PlaceSession): NowPlaying {
        // A place on its way to its bridge is told as the bridge's already: that is what stays written
        // when the app stops running.
        val going = !demo && handover.isLeaving(session.place.key)
        return NowPlaying(
            showId = session.config.id,
            showName = session.config.name,
            placeId = session.place.key,
            placeName = nameOf(session.place),
            demo = demo,
            lightCount = session.engine.count,
            paused = session.engine.isPaused && !going,
            listens = session.config.listens,
            startedAtMs = session.startedAtMs,
            onBridge = going,
        )
    }

    /**
     * A command did not reach its bridge. A bridge that no longer accepts the app loses the shows of its
     * places at once; the shows on the other bridges play on.
     */
    private fun onCommandFailed(bridgeId: String, command: HueCommand, error: Throwable) {
        playingPlaces.commandFailed(command, bridgeId)
        val link = linkOf(bridgeId) ?: return
        if (error is HueException.Unauthorized || error is HueException.CertificateChanged) {
            playingPlaces.stopBridge(bridgeId, restore = false)
            report(link, error)
        }
    }

    /**
     * Eight commands in a row to a bridge failed: it cannot be reached, and the shows of its places stop.
     * The shows on the other bridges play on.
     */
    private fun onBridgeOutOfReach(bridgeId: String) {
        val link = linkOf(bridgeId) ?: return
        val stopped = playingPlaces.stopBridge(bridgeId, restore = false) > 0
        link.state = BridgeState.UNREACHABLE
        link.problem = if (stopped) L10n.errorBridgeLost else L10n.hueErrorUnreachable
    }

    // endregion

    // region The sound of a show

    /**
     * What the show [showId] has for a sound and how it is set: the sound it came with, a file of the
     * person's own, switched off or not.
     */
    fun soundSetting(showId: String): SoundSetting {
        val cameWithApp = BuiltInSounds.of(showId)
        return SoundSetting(
            own = sounds[showId],
            cameWithApp = cameWithApp,
            off = cameWithApp != null && soundsOff[showId] == true,
            cameWithAppVolume = cameWithAppVolumes[showId] ?: ShowSoundInfo.DEFAULT_VOLUME,
        )
    }

    /**
     * The one sound to be heard (spec/show-sound.md): that of the show started last among those whose sound
     * is really heard. It waits while its show waits. A show whose sound is switched off or turned down to
     * nothing, every show while sounds are off in Settings, and a show whose copy is gone or cannot be
     * played, count as having none: then there are no media controls, the device's sound is not asked for,
     * and the notification and the service are those of a show without a sound.
     */
    private fun soundCue(all: List<PlaceSession>): SoundCue? {
        val broken = sound.state.value.failed
        val owner = SoundRules.owner(all) { session ->
            val id = session.config.id
            val setting = soundSetting(id)
            setting.heard(playSounds) && id !in broken && (setting.own == null || soundFiles.has(id))
        } ?: return null
        val id = owner.config.id
        val setting = soundSetting(id)
        return SoundCue(
            key = "${owner.order}/${soundVersions[id] ?: 0}",
            showId = id,
            placeId = owner.place.key,
            uri = setting.uri(ownUri = Uri.fromFile(soundFiles.fileFor(id)).toString()) ?: return null,
            volume = setting.volume,
            playing = !owner.engine.isPaused,
        )
    }

    /** Tells the player which sound is to be heard, and what its controls say about it. */
    private fun follow(heard: SoundCue?, status: PlayingStatus?) {
        cue = heard
        val words = status?.takeIf { heard != null }?.let { NotificationContent.of(it) }
        sound.follow(heard, words?.let { ShowSound.About(it.title, it.text, it.stopLabel, showFor(it.showId)) })
    }

    /** A show's sound is missing when the person's file for it is gone, or the sound could not be played. */
    private fun refreshMissingSounds() {
        val broken = sound.state.value.failed
        val missing = (sounds.keys.filter { !soundFiles.has(it) } + broken.filter { soundSetting(it).has }).toSet()
        if (missing != missingSounds) missingSounds = missing
    }

    /** Changes how loud a show's sound is, at once if it is the one that is heard. */
    fun setSoundVolume(showId: String, volume: Double) {
        val value = volume.coerceIn(ShowSoundInfo.MIN_VOLUME, ShowSoundInfo.MAX_VOLUME)
        val own = sounds[showId]
        when {
            own != null -> sounds[showId] = own.copy(volume = value)
            BuiltInSounds.of(showId) != null -> cameWithAppVolumes[showId] = value
            else -> return
        }
        // A sound turned down to nothing is not playing; turned up again, it is.
        if (sessions.any { it.config.id == showId }) settle()
    }

    /** Remembers the volume for next time; called when the slider is let go. */
    fun saveSoundVolume(showId: String) {
        val own = sounds[showId]
        if (own != null) {
            storage.saveSound(showId, own)
        } else {
            cameWithAppVolumes[showId]?.let { storage.saveCameWithAppVolume(showId, it) }
        }
    }

    /** Switches the sound of a built-in show off or on. Whatever sound the show has is left as it is. */
    fun setSoundOn(showId: String, on: Boolean) {
        if (BuiltInSounds.of(showId) == null) return
        if (on) soundsOff.remove(showId) else soundsOff[showId] = true
        storage.setSoundOff(showId, !on)
        if (on) {
            sound.forgive(showId)
            sound.wake()
            refreshMissingSounds()
        }
        if (sessions.isNotEmpty()) settle()
    }

    /** "Play sounds with shows": off, no show makes a sound, and every show's sound is left as it is. */
    fun updatePlaySounds(enabled: Boolean) {
        playSounds = enabled
        storage.playSounds = enabled
        if (enabled) sound.wake()
        if (sessions.isNotEmpty()) settle()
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
        // The person has chosen: a sound that was still to be fetched for this show is no longer wanted.
        val brokenOff = forgetAwaitedSound(showId)
        viewModelScope.launch {
            var copy: File? = null
            try {
                brokenOff?.join()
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
                        val info = ShowSoundInfo(name, soundSetting(showId).volume)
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

    /**
     * Takes the person's file away from a show and deletes the copy. A show of their own then has no sound.
     * A built-in show goes back to the sound that came with the app, at full volume.
     */
    fun removeSound(showId: String) {
        forgetAwaitedSound(showId)
        val had = sounds.remove(showId) != null
        cameWithAppVolumes.remove(showId)
        storage.removeSound(showId)
        soundFiles.delete(showId)
        if (!had) return
        soundVersions[showId] = (soundVersions[showId] ?: 0) + 1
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

    fun updateShowsGoOn(enabled: Boolean) {
        showsGoOn = enabled
        storage.showsGoOn = enabled
    }

    /**
     * The app is no longer visible. A show carries on while its notification is up. Without one the app
     * cannot keep playing: the bridge carries the show on, or, when shows are not to go on without the app,
     * the show stops sending and the lights hold their last state until the app is back. Live Sound always
     * waits, because it only listens while the app is on screen.
     */
    fun onBackground() {
        inBackground = true
        settle()
    }

    fun onForeground() {
        inBackground = false
        notTaken.clear()
        // The user may have allowed the microphone in the system settings in the meantime.
        if (microphone.isAllowed) microphoneBlocked = false
        // A place that was on its way to its bridge stays with the app, which can play again.
        if (leaveJob?.isActive != true) {
            for (key in handover.leavingPlaces) {
                if (handover.giveUp(key, still = false)) playingPlaces.takenBack(key)
            }
        }
        settle()
        takeOver()
    }

    /**
     * The app is about to stop playing without Stop having been pressed: it was swiped away from the recent
     * apps, its last screen was closed, or the device is shutting down. The shows go on without it
     * (spec/on-the-bridge.md, section 4): every place is handed over to its bridge, each bridge by itself.
     *
     * What cannot go on ends as every show did before, the way Stop ends it, lights put back and all: a
     * show that follows sound, a show the person paused, a place its bridge would not take, and every show
     * when shows are not to go on without the app. In demo mode nothing is handed to anyone; the places
     * are remembered, and play again when the app is back.
     *
     * It runs on [sendScope], which outlives the screens, and the service stays until it is done.
     */
    override fun leave() {
        if (leaveJob?.isActive == true) return
        val all = playingPlaces.sessions
        if (all.isEmpty()) return
        // What cannot go on ends at once.
        for (session in all) {
            if (!handover.canHandOver(session)) stopShow(session.place.key)
        }
        // A place that left the screen without a notification may be on its way to its bridge already.
        val going = playingPlaces.sessions.filter { !handover.isLeaving(it.place.key) }
        if (going.isEmpty() && handover.leavingPlaces.isEmpty()) return
        val job = sendScope.launch {
            ShowRemote.whileWorking {
                withTimeoutOrNull(MAX_LEAVE_MS) {
                    coroutineScope {
                        for (onBridge in going.groupBy { it.place.bridgeId }.values) {
                            launch {
                                for (session in onBridge) {
                                    handover.handOver(session, if (demo) null else lightsOf(session.place), restoreOnStop)
                                }
                            }
                        }
                    }
                    while (handover.leavingPlaces.isNotEmpty()) delay(DRAIN_POLL_MS)
                }
                // What no bridge took, or took too long over, ends as it always did here.
                if (stopPlaying(restoreOnStop) > 0) holdUntilSent()
            }
        }
        leaveJob = job
        ShowRemote.leaving = job
        job.invokeOnCompletion {
            if (ShowRemote.leaving === job) ShowRemote.leaving = null
        }
        // The places on their way are told as the bridge's from now on.
        if (job.isActive) settle()
    }

    /**
     * The app's last screen is gone, for example because the app was swiped away. Nobody pressed Stop, so
     * the shows go on without the app ([leave]). [viewModelScope] is already cancelled here; the requests
     * that hand the places over, and the commands that put lights back, go out on [sendScope], which is
     * closed once they have.
     */
    override fun onCleared() {
        leave()
        app.unregisterReceiver(shutdownReceiver)
        sound.close()
        val handingOver = leaveJob
        sendScope.launch {
            handingOver?.join()
            lastDrain?.join()
            ShowRemote.detach(this@AppViewModel)
            // From here on the widgets say what goes on without the app.
            Widgets.changed(app)
            sendScope.cancel()
        }
        super.onCleared()
    }

    // endregion

    // region For the notification, the launcher shortcuts and assistants

    override val shows: List<ShowConfig> get() = allShows

    override val places: List<PlaceInfo> get() = placeInfos()

    /** What plays, whoever plays it: the app, or a bridge that carries a show on. */
    override val playing: List<NowPlaying>
        get() = (
            playingPlaces.sessions.map { describe(it) } +
                handover.carriedPlaces.filter { !it.demo }.map { it.describe(showFor(it.showId)?.name) }
            ).sortedBy { it.startedAtMs }

    /**
     * What the widgets are told (spec/widgets.md, section 4). A bridge that has not answered yet, or cannot be
     * reached, lists no places; the ones it had when it was last asked are still there to choose.
     */
    override fun forWidgets(): WidgetFacts {
        val list = placeList
        val listed = list.sections.flatMap { section ->
            section.places.map { WidgetPlace(it.key, it.name, bridge = section.name.takeIf { list.several }) }
        }
        val quiet = if (demo) emptySet() else links.filter { it.groups.isEmpty() || it.state != BridgeState.REACHABLE }.map { it.id }.toSet()
        val remembered = if (quiet.isEmpty()) emptyList() else WidgetMemory(app).places
        val known = listed.map { it.key }.toSet()
        return WidgetFacts(
            ready = phase == Phase.READY,
            shows = allShows,
            places = listed + remembered.filter { it.key !in known && PlaceKey.bridgeOf(it.key) in quiet },
            currentPlace = currentPlace?.key ?: chosenPlaceKey.takeIf { !demo },
            playing = playing,
        )
    }

    private fun placeInfos(): List<PlaceInfo> = placeList.infos(
        currentKey = currentPlace?.key,
        formerBridgeId = if (demo) null else storage.formerBridgeId,
        countIn = { countIn(it) },
    )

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
     * no bridge has is refused, and so is a name several bridges have when it cannot be told which is meant;
     * the show is not started anywhere else.
     */
    override suspend fun play(showId: String, place: String?): PlayOutcome {
        val config = showFor(showId) ?: return PlayOutcome.Failed(null)
        if (phase != Phase.READY) return PlayOutcome.NotSetUp
        if (place != null && !refreshing) refusal(placeInfos().find(place))?.let { return it }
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
            val found = placeInfos().find(place)
            refusal(found)?.let { return it }
            placeList.place((found as? PlaceFound.One)?.place?.id)
        }
        startShow(config, target)
        startJob?.join()
        return if (target != null && sessionIn(target.key)?.config?.id == config.id) {
            PlayOutcome.Started
        } else {
            PlayOutcome.Failed(trouble?.message)
        }
    }

    /**
     * Start, on a widget: the show starts in the place with this key, or in the current place, as the app's
     * own Play button starts it. The service is in the foreground by now, so the app may play without its
     * screen. Returns what is to be said when the show did not start, or null.
     */
    suspend fun playFromWidget(showId: String, placeKey: String?): String? {
        // The person asks for a show, so its notification is wanted again.
        notificationDismissed = false
        // What the bridges carry on has to be known first: the new show may have to make way for itself there.
        withTimeoutOrNull(MAX_REFRESH_WAIT_MS) {
            while (!carriedKnown || refreshing) delay(DRAIN_POLL_MS)
        }
        // A bridge that did not answer lists no places. That is not the same as a place that is gone.
        val asked = placeKey ?: chosenPlaceKey.takeIf { !demo }
        val listed = if (asked == null) currentPlace != null else placeList.place(asked) != null
        val silent = links.firstOrNull { it.problem != null && (asked == null || it.id == PlaceKey.bridgeOf(asked)) }
        if (!demo && !listed && silent != null) return aboutBridge(silent, silent.problem.orEmpty())
        return when (val outcome = play(showId, placeKey)) {
            PlayOutcome.Started -> null
            PlayOutcome.NotSetUp -> L10n.widgetConnectFirst
            PlayOutcome.NoSuchPlace -> L10n.intentErrorUnknownPlace
            PlayOutcome.PlaceOnSeveralBridges -> L10n.intentErrorAmbiguousPlace
            is PlayOutcome.Failed -> outcome.reason
            // The notification was switched off since the widget was drawn; drawn again, it opens the app.
            PlayOutcome.NeedsAppOnScreen, PlayOutcome.NeedsMicrophone -> null
        }
    }

    /** Whether the sound of a show would be heard if it started now. */
    fun wouldSound(showId: String): Boolean = soundSetting(showId).heard(playSounds)

    /** Why a request that names a place cannot be acted on, or null when the place is found. */
    private fun refusal(found: PlaceFound): PlayOutcome? = when (found) {
        is PlaceFound.One -> null
        PlaceFound.OnSeveralBridges -> PlayOutcome.PlaceOnSeveralBridges
        PlaceFound.None -> PlayOutcome.NoSuchPlace
    }

    /** Stops the show of the place that is named, or every show when none is: "Stop" without a place stops all. */
    override fun stop(place: String?): Int? {
        if (place == null) return stopAll()
        // A place of a bridge that cannot be reached is not listed, and its bridge may still carry a show on.
        val key = placeInfos().named(place)?.id ?: handover.carriedIn(place)?.key
            ?: playingPlaces.sessionIn(place)?.place?.key ?: return null
        return if (stopShow(key)) 1 else 0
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
        val placeKey = cue?.placeId ?: return
        playingPlaces.pauseByUser(placeKey, paused = true)
    }

    /** Play, on those controls: the show carries on, and the sound is asked for again if something took it. */
    override fun carryOnSoundingShow() {
        val placeKey = cue?.placeId ?: return
        sound.wake()
        if (!playingPlaces.pauseByUser(placeKey, paused = false)) settle()
    }

    // endregion

    /**
     * Something went wrong with one bridge. It is kept for that bridge, with what it means for it: only
     * pairing again helps when the bridge no longer accepts the app or is not the one that was paired, and a
     * bridge that does not answer cannot be reached until it is tried again.
     */
    private fun report(link: BridgeLink, error: HueException) {
        link.problem = error.message
        link.state = when {
            error is HueException.Unauthorized || error is HueException.CertificateChanged -> BridgeState.NEEDS_PAIRING
            error is HueException.Unreachable || link.state == BridgeState.ASKING -> BridgeState.UNREACHABLE
            else -> link.state
        }
    }

    companion object {
        const val DEMO_DOTS = 6
        private const val FIRST_GENERATION_MODEL = "BSB001"
        private const val PAIR_SECONDS = 30
        private const val PAIR_POLL_SECONDS = 2
        private const val SCAN_MS = 12_000L
        private const val RELOCATE_MS = 5_000L
        private const val MAX_FAILURES = 8

        /** Longer than putting fifty lights back takes; after it the app stops waiting for the bridge. */
        private const val MAX_DRAIN_MS = 10_000L
        private const val DRAIN_POLL_MS = 50L

        /**
         * How long the places may take to go to their bridges when the app's screens close. A bridge takes
         * one a second; after this, what is left ends as Stop ends it.
         */
        private const val MAX_LEAVE_MS = 30_000L

        /** How long a shutdown is made to wait for that. The system allows ten seconds. */
        private const val SHUTDOWN_WAIT_MS = 8_000L

        /** How long until a bridge that carries a show on and could not be reached is asked again. */
        private const val ASK_AGAIN_MS = 30_000L

        /**
         * The marks written into the app's scenes since the process started (spec/on-the-bridge.md, section 9).
         * They outlive a view model: a show may have been started by one that is gone.
         */
        private val marksOfThisRun = HashSet<String>()

        /** How long a request to play from outside the app waits for the lights to be fetched. */
        private const val MAX_REFRESH_WAIT_MS = 10_000L

        /** The longest name of a sound's file that is kept for showing. */
        private const val MAX_SOUND_NAME = 120

        fun lightCount(count: Int): String = L10n.countLights(count)
    }
}
