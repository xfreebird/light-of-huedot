import Foundation
import Observation

/// The app's state: which bridges it talks to, what it found there, and which shows are playing.
@MainActor
@Observable
final class AppModel {
    enum Phase {
        case launching, onboarding, ready
    }

    /// What became of a request to play a show that did not come from the app's own screens.
    enum PlayOutcome: Equatable {
        /// `place` is nil in demo mode, where the show plays on screen only.
        case started(show: String, place: String?, lights: Int)
        case notConnected
        case unreachable
        case noLights
        case unknownShow
        /// The request named a place no bridge has. Nothing is started anywhere else.
        case unknownPlace
        /// The show follows sound and the person has not allowed the microphone.
        case microphoneDenied
    }

    /// What became of an audio file that was picked as a show's sound.
    enum SoundOutcome: Equatable {
        case added
        /// Larger than 100 MB.
        case tooLarge
        /// This device cannot play the file, or it could not be read.
        case unplayable
    }

    /// The dots of the first demo place, which is the one the screens act on to begin with.
    static let demoDotCount = DemoPlace.room.dotCount
    /// A show is stopped when this many commands in a row fail to reach the bridge.
    static let failureLimit = 8

    private(set) var phase: Phase = .launching
    private(set) var isDemo = false
    /// The paired bridges, in the order they were paired, each with its own connection and state
    /// (spec/bridges.md).
    private(set) var links: [BridgeLink] = []
    /// The dots and places of demo mode, by the bridge of demo mode they are on.
    private var demoDots: [HueLight] = []
    private var demoPlaces: [BridgePlaces] = []
    private(set) var selectedGroupID: String?
    /// Which places play which shows, and how their lights looked before (spec/rooms.md).
    private(set) var board = PlaceBoard()
    /// The running part of each playing place, by the place's id.
    private var runs: [String: Run] = [:]
    private(set) var tunings: [String: ShowTuning]
    /// What each show keeps about the audio file it was given, by the show's id (spec/show-sound.md).
    private(set) var sounds: [String: ShowSound] = [:]
    /// What was changed about the sounds the built-in shows came with, by the show's id.
    private(set) var builtInSounds: [String: BuiltInSoundSetting]
    /// The switch "Play sounds with shows". Off, no show makes a sound, and each keeps the one it has.
    private(set) var playsSounds: Bool
    /// The shows whose sound is switched off on this device alone, which is how an Apple TV does it: it
    /// changes nothing the person's other devices have.
    private(set) var silencedShows: Set<String>
    /// The shows whose sound could not be played when it was tried: the copy is damaged.
    private(set) var brokenSounds: Set<String> = []
    /// The shows made in the editor, oldest first.
    private(set) var customShows: [CustomShow]
    /// The screens opened on top of the home screen.
    var path: [Route] = []
    private(set) var restoreOnStop: Bool
    private(set) var keepAwake: Bool
    /// Light, dark, or as the device is.
    private(set) var appearance: Appearance
    /// The microphone was refused when the show that follows sound was last asked for, so it did not start.
    /// Its screen says what to do about it.
    private(set) var microphoneDenied = false
    /// The switch "Keep my shows in iCloud".
    private(set) var keepsShowsInCloud: Bool
    /// The switch "Shows go on without the app": when the app cannot keep playing, the Hue Bridge
    /// carries a show on by itself (spec/on-the-bridge.md).
    private(set) var carriesOn: Bool
    /// The bridges, by id, that could not take a show when the app last left: they refused it or did
    /// not answer. Shows there pause, and Settings says so.
    private(set) var refusedBridges: Set<String>
    /// The shows no longer fit in iCloud, so they are kept on this device only.
    private(set) var cloudIsFull = false
    /// The person's iCloud storage had no room for the sound of a show, so that sound is kept on this
    /// device only (spec/show-sound.md, section 4).
    private(set) var cloudSoundsHaveNoRoom = false
    /// The sound of a show is larger than iCloud takes, so it is kept on this device only.
    private(set) var cloudSoundsTooLarge = false
    /// The sounds the person's other devices have and this one does not yet: the show's id and the
    /// name of the file that is on its way from iCloud.
    private(set) var awaitedSounds: [String: String] = [:]
    /// The sounds that came with community shows and are not here: on their way from the website, or
    /// they could not be fetched (spec/community-sound.md, section 4). By the show's id. Kept on this
    /// device only, until the person has the sound or leaves it.
    private(set) var soundOffers: [String: CommunitySound] = [:]
    /// The shows whose sound is being fetched from the website right now.
    private(set) var fetchingSounds: Set<String> = []
    /// The list of places on the home screen, while it is up.
    var showsPlaces = false
    /// The next show's screen opens moved up to the show's sound. Pictures of the app ask for it.
    var opensAtSound = false
    /// The sheet that adds a show from a link, while it is up.
    var linkEntry: LinkEntry?
    /// A short message about a link that came in, shown once.
    var linkNotice: String?

    @ObservationIgnored private let storage: Storage
    @ObservationIgnored private var startToken = 0
    @ObservationIgnored private var bootstrapTask: Task<Void, Never>?
    /// What the show that follows sound listens with. Tests put a stand-in here.
    @ObservationIgnored var microphone: SoundInput = SoundListener()
    /// Called when the shows the user made have changed, so Siri and Spotlight can be told.
    @ObservationIgnored var onShowsChanged: (() -> Void)?
    /// Called when a show was started from the app's own screens.
    @ObservationIgnored var onShowStarted: ((ShowConfig) -> Void)?
    /// Called when a show starts, pauses, carries on or ends in any place, with everything that plays
    /// then, in the order it was started (empty: nothing). The Live Activity is kept up to date from here.
    @ObservationIgnored var onPlaybackChanged: (([PlaybackStatus]) -> Void)?
    /// What `onPlaybackChanged` was last told, so that it hears of changes only.
    @ObservationIgnored private var reportedPlayback: [PlaybackStatus] = []
    /// Whether the app is on screen. Only iOS, tvOS and visionOS ever say that it is not.
    @ObservationIgnored private var isInFront = true
    /// The computer is going to sleep, or the app is being quit: whatever is on screen, the app cannot
    /// go on. Only a Mac ever says so.
    @ObservationIgnored private var isLeaving = false
    /// What demo mode does in the place of a bridge when the app is back (each bridge has its own line of
    /// work, see `BridgeLink`).
    @ObservationIgnored private let demoWork = WorkLine()
    @ObservationIgnored private var isBringingDemoBack = false
    /// Looks for a paired bridge by its id, whose address may have changed. Tests put a stand-in here.
    @ObservationIgnored var findBridge: (String) async -> String? = { await HueDiscovery().locate(bridgeID: $0) }
    /// What is remembered between two runs of the app of the places that were handed over.
    @ObservationIgnored private var savedHandOvers: [HandOver]
    /// Runs a piece of work that has to finish although the app is on its way out. Where the system
    /// suspends an app that leaves the screen, the app puts something here that asks for the time.
    @ObservationIgnored var finishing: (@escaping @MainActor () async -> Void) -> Void = { work in
        Task { @MainActor in await work() }
    }
    /// Plays the sounds of shows. The app puts its player here when it starts; nil where there is none
    /// (tests of other things), and then no show is heard.
    @ObservationIgnored var soundOutput: (any ShowSoundOutput)? {
        didSet {
            soundOutput?.onEvent = { [weak self] event in self?.soundEvent(event) }
            playbackChanged()
        }
    }
    /// Where the copies of the audio files are. Nil where shows have no sounds.
    @ObservationIgnored private let soundLibrary: SoundLibrary?
    /// Which sound plays.
    @ObservationIgnored private var director = SoundDirector()
    /// False on a device that plays the sounds iCloud brings and gives a show none itself (Apple TV).
    @ObservationIgnored private let changesSounds: Bool
    /// Where the audio files are kept between the person's devices. Nil where there is no such place:
    /// then every sound stays on the device it was added on.
    @ObservationIgnored private let soundCloud: (any SoundCloud)?
    /// Keeps the sounds the same on the person's other devices. Nil where they stay on this one.
    @ObservationIgnored private let soundSync: SoundSync?
    /// What is under way for the sounds in iCloud, by the show's id: one thing at a time for each show.
    @ObservationIgnored private var soundTasks: [String: Task<Void, Never>] = [:]
    /// The shows whose record is to be deleted when what is under way for them is done.
    @ObservationIgnored private var deletesAfterwards: Set<String> = []
    /// The shows whose sound was switched on again: iCloud may still have the record of their file.
    @ObservationIgnored private var perhapsSent: Set<String> = []
    /// The merge that waits for the volume to come to rest.
    @ObservationIgnored private var soundSyncSoon: Task<Void, Never>?
    /// Copies whose sum could not be worked out, by file name. They are not tried again in this run.
    @ObservationIgnored private var unmeasurable: Set<String> = []
    /// Asks the website for the sound of a community show. The app puts its fetcher here when it starts;
    /// nil where nothing is fetched (Apple TV), and then a link's sound is passed over.
    @ObservationIgnored var soundFetcher: (any SoundFetcher)?
    /// The fetches from the website that are under way, by the show's id.
    @ObservationIgnored private var offerTasks: [String: Task<Void, Never>] = [:]
    /// The time between two looks at a bridge's scenes while the app plays there, and how long after its
    /// start a show tells its lights everything once more (spec/on-the-bridge.md, section 9), in seconds.
    @ObservationIgnored var lookInterval: TimeInterval = 3
    @ObservationIgnored var repeatAfter: TimeInterval = 8
    /// Every mark this run of the app has put into a scene, or meant to.
    @ObservationIgnored private var marksOfThisRun: Set<String> = []
    /// The time between two group commands to a bridge, requests about scenes among them: the second
    /// a bridge needs. Tests of other things than that second shorten it before they connect.
    @ObservationIgnored var groupInterval: TimeInterval = 1
    /// Where the bridge is reached. Tests put a stand-in here.
    @ObservationIgnored private let transport: (PairedBridge) -> any HueHTTP
    /// Keeps the shows the same on the person's other devices. Nil where there is no store for that (tests).
    @ObservationIgnored private let sync: ShowSync?
    @ObservationIgnored private let cloudAccount: () -> Bool
    /// A message that waits for the sheet to close, because two things cannot come up at once.
    @ObservationIgnored private var noticeAfterSheet: String?
    /// True once `showForPictures` has put a show on the screens that must not leave this run of the app.
    @ObservationIgnored private var holdsPictureShow = false

    /// `cloud` is where the shows are kept between the person's devices; with nil they stay on this one.
    /// With `cloudWrites` false this device takes in what the others made and never writes (Apple TV).
    /// `sounds` is where the audio files of shows are kept; with nil no show has a sound. `soundCloud` is
    /// where those files are kept between the person's devices; with nil, or without `cloud`, each
    /// sound stays on the device it was added on.
    init(
        storage: Storage = Storage(),
        cloud: CloudStore? = nil,
        cloudWrites: Bool = true,
        cloudAccount: @escaping () -> Bool = { ICloudShowStore.isAccountAvailable },
        now: @escaping () -> Date = Date.init,
        transport: @escaping (PairedBridge) -> any HueHTTP = { HueTransport(host: $0.host, pinnedFingerprint: $0.fingerprint) },
        sounds soundLibrary: SoundLibrary? = nil,
        soundCloud: (any SoundCloud)? = nil
    ) {
        self.storage = storage
        self.cloudAccount = cloudAccount
        self.transport = transport
        self.soundLibrary = soundLibrary
        self.soundCloud = soundCloud
        changesSounds = cloudWrites
        sounds = soundLibrary?.load() ?? [:]
        soundOffers = soundLibrary?.loadOffers() ?? [:]
        if let cloud, let soundLibrary, soundCloud != nil {
            let soundSync = SoundSync(
                cloud: cloud, state: soundLibrary.loadSyncState(), isOn: storage.showsInCloud, writes: cloudWrites, now: now
            )
            soundSync.onStateChanged = { soundLibrary.saveSyncState($0) }
            self.soundSync = soundSync
        } else {
            soundSync = nil
        }
        tunings = storage.tunings
        builtInSounds = storage.builtInSounds
        playsSounds = storage.playsSounds
        silencedShows = storage.silencedShows
        customShows = storage.customShows
        restoreOnStop = storage.restoreOnStop
        keepAwake = storage.keepAwake
        appearance = storage.appearance
        storage.takeInFormerBridge()
        selectedGroupID = storage.selectedGroupID
        keepsShowsInCloud = storage.showsInCloud
        carriesOn = storage.carriesOn
        refusedBridges = storage.refusedBridges
        // A hand-over that was kept while the app knew one bridge names its place without the bridge.
        savedHandOvers = storage.handOvers.map(\.marked)
        if let cloud {
            let sync = ShowSync(cloud: cloud, ledger: storage.showLedger, isOn: storage.showsInCloud, writes: cloudWrites, now: now)
            sync.onLedgerChanged = { [storage] ledger in storage.showLedger = ledger }
            self.sync = sync
        } else {
            sync = nil
        }
        syncShows()
    }

    // MARK: - Derived state

    /// The places of every bridge as one list, and what each of them is called. In demo mode, the places of
    /// the bridges that are not there.
    var placeList: PlaceList {
        guard !isDemo else { return PlaceList(demoPlaces) }
        // A bridge that cannot be reached has no places for as long as that lasts. With one bridge the
        // list stays as it was last read, as it always did.
        let isAlone = links.count == 1
        return PlaceList(links.map { link in
            BridgePlaces(id: link.id, name: link.bridge.name, places: isAlone || link.state == .reachable ? link.groups : [])
        })
    }

    /// Every place of every bridge.
    var groups: [HueGroup] { placeList.all }

    /// Every light of every bridge; in demo mode, every dot.
    var lights: [HueLight] { isDemo ? demoDots : links.flatMap(\.lights) }

    /// The current place, among the places of all bridges: the one the screens act on.
    var selectedGroup: HueGroup? { placeList.current(selectedGroupID) }

    /// The current place as it is called where it stands by itself.
    var selectedPlaceName: String? { selectedGroup.map(name(of:)) }

    /// What a place is called where it stands by itself: with its bridge's name when another bridge has a
    /// place of the same name.
    func name(of place: HueGroup) -> String { placeList.nameAlone(place) }

    /// The lights the next show will drive, in dot order: those of the current place.
    var targetLights: [HueLight] {
        selectedGroup.map(lights(in:)) ?? []
    }

    /// The lights of a place that a show can drive, in dot order.
    func lights(in group: HueGroup) -> [HueLight] {
        let known = isDemo ? demoDots : link(of: group)?.lights ?? []
        let byID = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return group.lightIDs.compactMap { byID[$0] }
    }

    // MARK: - The bridges

    private func link(_ bridgeID: String?) -> BridgeLink? {
        bridgeID.flatMap { id in links.first { $0.id == id } }
    }

    /// The bridge a place is on; nil in demo mode.
    private func link(of place: HueGroup) -> BridgeLink? {
        isDemo ? nil : link(place.bridgeID)
    }

    /// An identifier of a place as it is now. One that was kept while the app knew one bridge names no
    /// bridge, and means that place on the bridge the app was paired with then.
    private func current(_ placeID: String) -> String {
        guard PlaceID.bridge(placeID) == nil, !isDemo, let former = storage.formerBridgeID else { return placeID }
        return PlaceID.of(placeID, on: former)
    }

    /// The bridges as Settings and the list of places show them. Demo mode names its own only when it was
    /// started with several.
    var bridges: [BridgeStatus] {
        let list = placeList
        guard !isDemo else {
            return list.sections.map { section in
                BridgeStatus(
                    id: section.id, name: section.name, host: nil, state: .reachable,
                    lightCount: section.places.reduce(0) { $0 + $1.lightIDs.count }, isRefreshing: false
                )
            }
        }
        return zip(links, list.sections).map { link, section in
            BridgeStatus(
                id: link.id, name: section.name, host: link.bridge.host, state: link.state,
                lightCount: link.lights.filter(\.supportsDimming).count, isRefreshing: link.isRefreshing
            )
        }
    }

    /// What is wrong with the bridges, for the home screen; empty in demo mode and when nothing is.
    var troubles: [BridgeTrouble] {
        guard !isDemo else { return [] }
        return links.compactMap { link in
            guard let problem = link.problem else { return nil }
            return BridgeTrouble(
                id: link.id, message: about(link, problem), needsPairing: link.state == .needsPairing, isRefreshing: link.isRefreshing
            )
        }
    }

    /// A message about a bridge: with several, the bridge's name comes first.
    private func about(_ link: BridgeLink, _ message: String) -> String {
        placeList.bridgeName(link.id).map { L10n.bridgeNamedMessage(bridge: $0, message: message) } ?? message
    }

    var connectionError: String? { troubles.first?.message }

    var isRefreshing: Bool { !isDemo && links.contains(where: \.isRefreshing) }

    /// No bridge accepts the app any more; only pairing again helps. With several, the ones that do are
    /// used as usual.
    var needsPairing: Bool {
        !isDemo && !links.isEmpty && links.allSatisfy { $0.state == .needsPairing }
    }

    /// Whether this device is paired with a bridge, so that it cannot be chosen for pairing.
    func isPaired(_ bridgeID: String) -> Bool {
        if isDemo { return demoPlaces.contains { $0.id == bridgeID } }
        return links.contains { $0.id == bridgeID && $0.state != .needsPairing }
    }

    /// Whether Settings lists the bridges and offers to add one: always with a bridge, and in demo mode
    /// when it was started with several. What a person sees of demo mode is one bridge, which nothing
    /// names.
    var listsBridges: Bool {
        isDemo ? storage.demoBridgeCount > 1 : !links.isEmpty
    }

    /// True when two places could play at the same time, because they share no light. With one room,
    /// which the whole home repeats, there is nothing to tell apart and the screens stay as they were.
    var hasSeveralPlaces: Bool {
        groups.indices.contains { first in
            groups[(first + 1)...].contains { !$0.lightIDs.isEmpty && !groups[first].lightIDs.isEmpty && !$0.sharesLights(with: groups[first]) }
        }
    }

    // MARK: - What plays where

    /// The places that play, each with its show, in the order they were started.
    var sessions: [PlaySession] {
        let list = placeList
        return board.playing.compactMap { entry in
            guard let run = runs[entry.place.id] else { return nil }
            var place = entry.place
            place.name = list.nameAlone(place)
            return PlaySession(
                place: place, show: run.config, engine: run.engine, startedAt: entry.startedAt,
                isOnBridge: run.isCarried, isLeaving: run.isHandingOver
            )
        }
    }

    var isPlaying: Bool { !board.isEmpty }

    /// What plays in one place; nil when nothing does.
    func session(in placeID: String?) -> PlaySession? {
        guard let placeID = placeID.map(current) else { return nil }
        return sessions.first { $0.place.id == placeID }
    }

    /// What plays in the current place, the one the screens act on.
    var currentSession: PlaySession? {
        session(in: selectedGroup?.id)
    }

    /// The show that plays in the current place.
    var activeShowID: String? { currentSession?.show.id }

    var activeShow: ShowConfig? { currentSession?.show }

    /// The engine of the show that plays in the current place.
    var engine: ShowEngine? { currentSession?.engine }

    /// Whether a bridge has a place with this id. A place that is gone from its bridge still counts for as
    /// long as its show plays, so that it can be stopped.
    func knows(placeID: String) -> Bool {
        let id = current(placeID)
        return groups.contains { $0.id == id } || board.playing(in: id) != nil
    }

    /// The place an identifier stands for, as it was given now or in an earlier version.
    func place(withID placeID: String) -> HueGroup? {
        placeList.place(current(placeID))
    }

    /// What a show's card says of it: nothing when it plays nowhere, "On the bridge" when the Hue
    /// Bridge carries it on wherever it plays, and "Playing" otherwise.
    func playingWord(showID: String) -> String? {
        let places = sessions.filter { $0.show.id == showID }
        guard !places.isEmpty else { return nil }
        return places.allSatisfy(\.isOnBridge) ? L10n.commonOnTheBridge : L10n.commonPlaying
    }

    /// Whether a show plays in any place.
    func isPlaying(showID: String) -> Bool {
        board.playing.contains { $0.showID == showID }
    }

    /// The session a request without a place means when it says "the show that is playing": the one of
    /// the current place, or else the one started last.
    var leadingSession: PlaySession? {
        currentSession ?? sessions.last
    }

    /// Everything that plays, as it is told to the Lock Screen and the Dynamic Island, the Mac's menu bar
    /// and the watch, in the order it was started; empty when nothing plays.
    var playback: [PlaybackStatus] {
        sessions.map { session in
            PlaybackStatus(
                placeID: session.place.id,
                showID: session.show.id,
                showName: session.show.name,
                colors: Array(session.show.palette.prefix(PlaybackStatus.maxColors)),
                place: session.place.name,
                isOnScreenOnly: isDemo,
                lightCount: session.place.lightIDs.count,
                isPaused: session.isPaused,
                // Said from the moment the bridge is asked: the app may be suspended before it could say
                // it again. A bridge that does not take the show corrects it.
                isOnBridge: session.isOnBridge || session.isLeaving,
                startedAt: session.startedAt
            )
        }
    }

    /// A built-in show or one made in the editor.
    func show(id: String) -> ShowConfig? {
        ShowCatalog.show(id: id) ?? customShow(id: id)?.config
    }

    func customShow(id: String) -> CustomShow? {
        customShows.first { $0.id == id }
    }

    func tuning(for showID: String) -> ShowTuning {
        tunings[showID] ?? ShowTuning()
    }

    /// False when this device is not signed in to iCloud, so the shows cannot travel.
    var cloudAccountAvailable: Bool { cloudAccount() }

    /// True when the stage should not say that a show plays in demo mode (see `Storage.isTakingStorePictures`).
    var hidesDemoCaption: Bool { storage.isTakingStorePictures }

    // MARK: - Launch and connection

    /// Loads what the app remembered and connects to the bridges. The screens and Siri may both ask for it;
    /// they wait for the same piece of work.
    func bootstrap() async {
        beginBootstrap()
        await bootstrapTask?.value
    }

    /// The part of `bootstrap` that does not wait for a bridge: what the app remembered is there
    /// when this returns, the places the bridges carry among it. Stop needs no more than that, and
    /// must not wait for a bridge that is slow.
    func beginBootstrap() {
        guard bootstrapTask == nil else { return }
        loadRemembered()
        let questions = isDemo ? [] : links.map(ask)
        bootstrapTask = Task {
            for question in questions {
                await question.value
            }
        }
    }

    /// Waits until a request can be carried out in a place, or with nil in the current one: until its
    /// bridge has answered or failed to. A bridge that is slow does not keep a request for another waiting.
    private func bootstrap(for placeID: String?) async {
        beginBootstrap()
        let wanted = (placeID.map(current) ?? selectedGroupID).flatMap(PlaceID.bridge)
        if let link = link(wanted), !isDemo {
            await link.refreshing?.value
        } else {
            await bootstrapTask?.value
        }
    }

    private func loadRemembered() {
        guard phase == .launching else { return }
        let saved = storage.bridges.map { (bridge: $0, key: KeychainStore.get(account: $0.id)) }
        // Without a single key (a backup that was restored on another device, for one) there is nothing to
        // talk to, and the app begins at the start. One bridge of several without its key is listed as one
        // that wants to be paired again.
        if saved.contains(where: { $0.key != nil }) {
            for (bridge, key) in saved {
                let link = BridgeLink(bridge: bridge)
                links.append(link)
                if let key {
                    connect(link, key: key)
                } else {
                    link.state = .needsPairing
                    link.problem = HueError.unauthorized.localizedDescription
                }
            }
            enter(.ready)
            resumeHandOvers()
        } else if storage.isDemo {
            enterDemo()
            resumeHandOvers()
        } else {
            enter(.onboarding)
        }
    }

    /// Called once a bridge has handed out a key. A bridge that is new to this device goes to the end of
    /// the list; one that was paired before keeps its place in it. The other bridges, and the shows that
    /// play there, are left alone.
    func completePairing(with found: DiscoveredBridge, appKey: String, fingerprint: String) async {
        let isAdding = phase == .ready && !isDemo
        if isDemo {
            stopAll()
            isDemo = false
            storage.isDemo = false
        }
        KeychainStore.set(appKey, account: found.id)
        let link = pair(PairedBridge(id: found.id, host: found.host, name: found.name, fingerprint: fingerprint), key: appKey)
        if isAdding {
            // Added from Settings, or paired again: back to where that was asked for.
            path.removeAll { $0.isAboutPairing }
        } else {
            enter(.ready)
        }
        await ask(link).value
    }

    private func pair(_ paired: PairedBridge, key: String) -> BridgeLink {
        let link: BridgeLink
        if let known = self.link(paired.id) {
            stop(bridgeID: known.id)
            known.bridge = paired
            link = known
        } else {
            link = BridgeLink(bridge: paired)
            links.append(link)
        }
        link.state = .asking
        link.problem = nil
        storage.bridges = links.map(\.bridge)
        connect(link, key: key)
        return link
    }

    func enterDemo() {
        stopAll()
        isDemo = true
        storage.isDemo = true
        // Three places that share no dot, so that several shows at once can be tried without a bridge.
        setUpDemo(bridges: Array(DemoBridge.allCases.prefix(storage.demoBridgeCount)))
        enter(.ready)
    }

    /// The bridges of demo mode, in this order: with one, which is what a person sees, it has all the
    /// places and nothing names it.
    private func setUpDemo(bridges: [DemoBridge]) {
        var dots: [HueLight] = []
        var places: [DemoPlace: HueGroup] = [:]
        for place in DemoPlace.allCases {
            let own = (dots.count + 1...dots.count + place.dotCount).map {
                HueLight(
                    id: "demo-\($0)",
                    name: L10n.demoDotName($0),
                    deviceID: "demo-device-\($0)",
                    supportsDimming: true,
                    supportsColor: true,
                    supportsColorTemperature: true
                )
            }
            dots += own
            places[place] = HueGroup(id: place.groupID, name: place.name, kind: .room, lightIDs: own.map(\.id), groupedLightID: nil)
        }
        demoDots = dots
        if storage.demoBridgeCount == 1 {
            demoPlaces = [BridgePlaces(id: "", name: L10n.hueBridge, places: DemoPlace.allCases.compactMap { places[$0] })]
        } else {
            demoPlaces = bridges.map { bridge in
                BridgePlaces(id: bridge.rawValue, name: bridge.name, places: bridge.places.compactMap { place in
                    var own = places[place]
                    own?.bridgeID = bridge.rawValue
                    return own
                })
            }
        }
    }

    func leaveDemo() {
        stopAll()
        isDemo = false
        storage.isDemo = false
        demoDots = []
        demoPlaces = []
        enter(.onboarding)
    }

    /// A bridge of demo mode that was disconnected is simply back: there is nothing to pair with.
    func addDemoBridge(_ bridgeID: String) {
        guard isDemo, let bridge = DemoBridge(rawValue: bridgeID), !isPaired(bridgeID) else { return }
        setUpDemo(bridges: demoPlaces.compactMap { DemoBridge(rawValue: $0.id) } + [bridge])
        path.removeAll { $0.isAboutPairing }
    }

    /// Pairs again with a bridge that no longer accepts the app. With one bridge that is done at the start,
    /// where the remembered bridge is kept until it succeeds; with several, where the person is, and the
    /// others are left alone.
    func beginPairingAgain(with bridgeID: String? = nil) {
        if links.count > 1, let link = link(bridgeID) ?? links.first(where: { $0.state == .needsPairing }) {
            path.append(.pair(DiscoveredBridge(id: link.id, host: link.bridge.host, name: link.bridge.name, modelID: nil)))
            return
        }
        stopAll()
        enter(.onboarding)
    }

    /// Returns to the home screen without pairing, when a remembered bridge is still there.
    func cancelPairingAgain() {
        guard !links.isEmpty, !isDemo else { return }
        enter(.ready)
    }

    /// Changes what the app shows as a whole; whatever was open on top of the old screen is closed.
    private func enter(_ next: Phase) {
        phase = next
        path = []
    }

    /// Disconnects one bridge: its key is removed from this device and the shows of its places stop, and
    /// only those. If the current place was one of its places, the first place of the first bridge that is
    /// left becomes the current one. Disconnecting the last bridge leads back to the start.
    func disconnectBridge(_ bridgeID: String) {
        if isDemo {
            disconnectDemoBridge(bridgeID)
            return
        }
        guard let link = link(bridgeID) else { return }
        let hadCurrentPlace = selectedGroupID.flatMap(PlaceID.bridge) == bridgeID || selectedGroup?.bridgeID == bridgeID
        stop(bridgeID: bridgeID)
        KeychainStore.delete(account: bridgeID)
        refusedBridges.remove(bridgeID)
        storage.refusedBridges = refusedBridges
        // The app's scenes on this bridge go with it; nothing else ever deletes them. The connection is
        // kept until that is done and the lights are back as they were.
        if let keeper = link.scenes {
            let work = link.work.add {
                await keeper.deleteOwn()
                await link.queue?.settle(within: 10)
            }
            finishing { await work.value }
        }
        link.askAgain?.cancel()
        link.watch?.cancel()
        links.removeAll { $0 === link }
        storage.bridges = links.map(\.bridge)
        if hadCurrentPlace {
            chooseFirstPlace()
        }
        if links.isEmpty {
            enter(.onboarding)
        }
        playbackChanged()
    }

    private func disconnectDemoBridge(_ bridgeID: String) {
        guard demoPlaces.contains(where: { $0.id == bridgeID }) else { return }
        let hadCurrentPlace = selectedGroup?.bridgeID == bridgeID
        stop(bridgeID: bridgeID)
        demoPlaces.removeAll { $0.id == bridgeID }
        if demoPlaces.isEmpty {
            leaveDemo()
        } else if hadCurrentPlace {
            chooseFirstPlace()
        }
    }

    private func chooseFirstPlace() {
        selectedGroupID = placeList.first?.id
        storage.selectedGroupID = selectedGroupID
    }

    /// Asks every bridge for its lights and places again.
    func refresh() async {
        guard !isDemo else { return }
        for question in links.map(ask) {
            await question.value
        }
    }

    /// Asks one bridge.
    func refresh(bridgeID: String) async {
        guard !isDemo, let link = link(bridgeID) else { return }
        await ask(link).value
    }

    /// Asks a bridge for its lights and places. The question is a piece of work of its own: whoever asked
    /// may be gone before the answer is there (the pairing screen closes the moment a bridge is paired,
    /// and what it had begun is cancelled with it), and whoever asks meanwhile waits for the same answer.
    private func ask(_ link: BridgeLink) -> Task<Void, Never> {
        if let refreshing = link.refreshing { return refreshing }
        let question = Task { @MainActor in
            await self.look(at: link)
            link.isRefreshing = false
            link.refreshing = nil
        }
        // A bridge without its key has nothing to be asked with.
        link.isRefreshing = link.api != nil
        link.refreshing = question
        return question
    }

    private func look(at link: BridgeLink) async {
        guard link.api != nil else { return }
        do {
            try await load(link)
        } catch HueError.unauthorized {
            fail(link, HueError.unauthorized.localizedDescription, needsPairing: true)
        } catch HueError.identityChanged {
            fail(link, HueError.identityChanged.localizedDescription, needsPairing: true)
        } catch {
            // The router may have given the bridge a new address. Look for it by id and try once more.
            if await relocate(link), (try? await load(link)) != nil {
                return
            }
            fail(link, L10n.hueErrorUnreachable, needsPairing: false)
        }
    }

    private func load(_ link: BridgeLink) async throws {
        guard let api = link.api else { return }
        let lights = try await api.lights()
        let groups = try await api.groups(for: lights)
        link.lights = lights
        link.groups = groups.map { $0.on(bridge: link.id) }
        link.state = .reachable
        link.problem = nil
        link.consecutiveFailures = 0
        // The bridge answers: the places it carries can be asked about now.
        if link.askAgain != nil {
            link.askAgain?.cancel()
            link.askAgain = nil
        }
        playbackChanged()
        // Its name is the one it gives itself, which the person may have changed in the Hue app.
        if let config = try? await api.config(), config.id == link.id, !config.name.isEmpty, config.name != link.bridge.name {
            link.bridge.name = config.name
            keep(link)
            playbackChanged()
        }
    }

    private func fail(_ link: BridgeLink, _ message: String, needsPairing: Bool) {
        link.problem = message
        link.state = needsPairing ? .needsPairing : .unreachable
    }

    private func connect(_ link: BridgeLink, key: String) {
        link.open(transport(link.bridge), key: key, groupInterval: groupInterval)
        link.queue?.onSuccess = { [weak link] in
            link?.consecutiveFailures = 0
        }
        link.queue?.onFailure = { [weak self, weak link] command, error in
            guard let self, let link else { return }
            self.commandFailed(command, error, on: link)
        }
    }

    /// Writes down what changed about a bridge that is still paired.
    private func keep(_ link: BridgeLink) {
        guard links.contains(where: { $0 === link }) else { return }
        storage.bridges = links.map(\.bridge)
    }

    private func relocate(_ link: BridgeLink) async -> Bool {
        guard let key = link.api?.appKey else { return false }
        guard let host = await findBridge(link.id), host != link.bridge.host else { return false }
        link.bridge.host = host
        keep(link)
        connect(link, key: key)
        return true
    }

    // MARK: - Target and settings

    /// Makes a place the current one: the place the screens act on. Nothing stops because of it.
    func select(groupID: String) {
        let id = current(groupID)
        // The place that stands in for a chosen one whose bridge is out of reach is chosen like any other.
        guard id != selectedGroupID else { return }
        selectedGroupID = id
        storage.selectedGroupID = id
    }

    /// Speed and brightness belong to the show, so a show that plays in two places changes in both.
    func setTuning(_ tuning: ShowTuning, for showID: String) {
        let clamped = tuning.clamped
        tunings[showID] = clamped
        storage.tunings = tunings
        for run in runs.values where run.config.id == showID {
            run.engine?.speed = clamped.speed
            run.engine?.brightness = clamped.brightness
        }
    }

    func setRestoreOnStop(_ value: Bool) {
        restoreOnStop = value
        storage.restoreOnStop = value
    }

    /// The switch "Shows go on without the app". Off: nothing is handed over, no scene is made or
    /// written, and a show pauses or stops when the app cannot go on. Scenes already made stay.
    func setCarriesOn(_ value: Bool) {
        guard value != carriesOn else { return }
        carriesOn = value
        storage.carriesOn = value
        // What a bridge refused is told about the switch as it was; it starts afresh.
        refusedBridges = []
        storage.refusedBridges = []
        playbackChanged()
    }

    /// The names of the bridges that could not carry a show on when the app last left; none when all did,
    /// or when nothing is handed over anyway.
    var carryOnRefusals: [String] {
        guard carriesOn else { return [] }
        if isDemo {
            return refusedBridges.contains(HandOver.demo) ? [bridges.first { !$0.id.isEmpty }?.name ?? L10n.hueBridge] : []
        }
        return bridges.filter { refusedBridges.contains($0.id) }.map(\.name)
    }

    func setKeepAwake(_ value: Bool) {
        keepAwake = value
        storage.keepAwake = value
        updateIdleTimer()
    }

    func setAppearance(_ value: Appearance) {
        appearance = value
        storage.appearance = value
        Platform.apply(value)
    }

    // MARK: - Shows made in the editor

    /// A fresh show for the editor to start from. Nothing is stored until it is saved.
    func newCustomShow() -> CustomShow {
        CustomShow(id: Self.newShowID(), name: unusedName(), steps: CustomShow.starterSteps)
    }

    private static func newShowID() -> String {
        CustomShow.idPrefix + UUID().uuidString.lowercased()
    }

    /// "My show", or "My show 2" and so on when that is taken.
    private func unusedName() -> String {
        let taken = Set(customShows.map(\.name))
        var name = CustomShow.defaultName
        var number = 2
        while taken.contains(name) {
            name = L10n.customNumberedName(name: CustomShow.defaultName, number: number)
            number += 1
        }
        return name
    }

    /// Stores a new or changed show and returns it as stored. A changed show stops if it was playing,
    /// because its steps are no longer the ones on the lights.
    @discardableResult
    func save(_ show: CustomShow) -> CustomShow {
        let clean = show.sanitized
        stop(showID: clean.id)
        if let index = customShows.firstIndex(where: { $0.id == clean.id }) {
            customShows[index] = clean
        } else {
            customShows.append(clean)
        }
        storage.customShows = customShows
        onShowsChanged?()
        syncShows()
        return clean
    }

    func deleteCustomShow(id: String) {
        stop(showID: id)
        customShows.removeAll { $0.id == id }
        storage.customShows = customShows
        if tunings.removeValue(forKey: id) != nil {
            storage.tunings = tunings
        }
        forgetSoundOffer(for: id)
        dropSound(for: id, noted: true)
        onShowsChanged?()
        syncShows()
    }

    // MARK: - The same shows on the person's other devices

    /// Takes in what the person's other devices did to the shows and to their sounds, and hands on what
    /// was done here. Called at launch, when the app comes to the front, when iCloud says something
    /// changed, and after a save or delete.
    func syncShows() {
        mergeShows()
        syncSounds()
    }

    private func mergeShows() {
        guard let sync, !holdsPictureShow else { return }
        let merged = sync.merge(customShows)
        if cloudIsFull != sync.isFull {
            cloudIsFull = sync.isFull
        }
        guard merged != customShows else { return }
        // A show that was changed or deleted elsewhere while it plays here stops, as it does when it is edited here.
        for playing in Set(board.playing.map(\.showID)) {
            if let before = customShow(id: playing), merged.first(where: { $0.id == playing }) != before {
                stop(showID: playing)
            }
        }
        customShows = merged
        storage.customShows = merged
        let ids = Set(merged.map(\.id))
        let orphaned = tunings.keys.filter { $0.hasPrefix(CustomShow.idPrefix) && !ids.contains($0) }
        if !orphaned.isEmpty {
            orphaned.forEach { tunings.removeValue(forKey: $0) }
            storage.tunings = tunings
        }
        // A show that was deleted on another device takes its sound with it here, and the sound that
        // was still to be fetched for it.
        for id in sounds.keys where id.hasPrefix(CustomShow.idPrefix) && !ids.contains(id) {
            dropSound(for: id, noted: true)
        }
        for id in soundOffers.keys where !ids.contains(id) {
            forgetSoundOffer(for: id)
        }
        // The screen of a show that is gone has nothing left to show.
        path.removeAll { route in
            guard case .show(let id) = route else { return false }
            return id.hasPrefix(CustomShow.idPrefix) && !ids.contains(id)
        }
        onShowsChanged?()
    }

    #if DEBUG
    /// Puts a show on the screens for this run of the app only, for its pictures (see `PictureArguments`).
    /// It is not stored, and for the rest of the run nothing is exchanged with iCloud, so that it does not
    /// travel either. It would be stored with the others if a show were saved or deleted by hand afterwards.
    func showForPictures(_ show: CustomShow) {
        holdsPictureShow = true
        customShows.removeAll { $0.id == show.id }
        customShows.append(show)
    }
    #endif

    func setKeepsShowsInCloud(_ value: Bool) {
        keepsShowsInCloud = value
        storage.showsInCloud = value
        sync?.isOn = value
        soundSync?.isOn = value
        syncShows()
    }

    // MARK: - Shows that arrive in a link

    /// What a link holds, set against the shows that are here.
    enum LinkContent: Equatable {
        /// A show this device does not have yet, ready to be added. It has no id until it is. `sound` is
        /// the sound the link names beside it, when it is a community show that comes with one and this
        /// device can fetch it.
        case offer(CustomShow, sound: CommunitySound? = nil)
        /// The person already has this very show, under this id.
        case already(id: String)
        case unreadable
    }

    /// Reads a web link, an app link or a bare token, with or without other text around it. Changes nothing.
    func read(link text: String) -> LinkContent {
        guard var show = ShowLink.show(from: text) else { return .unreadable }
        let unnamed = show.name.isEmpty
        show = show.sanitized
        // The same name and the same steps, as far as a link can tell them apart.
        let wanted = ShowLink.json(for: show)
        if let twin = customShows.first(where: { ShowLink.json(for: $0) == wanted }) {
            return .already(id: twin.id)
        }
        if unnamed {
            show.name = unusedName()
        }
        // A sound never makes a show unreadable: one that is not as the contract says is no sound.
        return .offer(show, sound: fetchesCommunitySounds ? ShowLink.sound(in: text) : nil)
    }

    /// A link came in from outside the app. The person is asked whether to add its show; nothing plays and
    /// nothing is stored until they say so.
    func receive(link text: String) async {
        await bootstrap()
        switch read(link: text) {
        case .offer(let show, let sound):
            linkEntry = .offer(show, sound: sound)
        case .already(let id):
            openExisting(showID: id)
        case .unreadable:
            tell(L10n.importInvalid)
        }
    }

    /// Adds a show that came in a link as a new show of this device, and opens its screen. It does not play.
    /// Before a bridge or demo mode is chosen there is no screen to open it on, and nothing on the Connect
    /// screen would tell that the show was kept; then a message says so.
    ///
    /// With `sound`, the sound the show comes with is fetched once the show is added; nothing is asked
    /// of the website before that, and the show is there whether or not the sound arrives.
    @discardableResult
    func add(shared show: CustomShow, sound: CommunitySound? = nil) -> CustomShow {
        var copy = show
        copy.id = Self.newShowID()
        let saved = save(copy)
        if let sound {
            fetchSound(sound, for: saved.id)
        }
        if phase == .ready {
            linkEntry = nil
            path = [.show(saved.id)]
        } else {
            tell(L10n.importNote)
        }
        return saved
    }

    /// The link held a show the person already has: its screen opens and a message says so.
    func openExisting(showID: String) {
        if phase == .ready {
            path = [.show(showID)]
        }
        tell(L10n.importAlready)
    }

    /// Call when the sheet for a link has closed.
    func linkSheetClosed() {
        guard let notice = noticeAfterSheet else { return }
        noticeAfterSheet = nil
        linkNotice = notice
    }

    private func tell(_ notice: String) {
        if linkEntry == nil {
            linkNotice = notice
        } else {
            noticeAfterSheet = notice
            linkEntry = nil
        }
    }

    // MARK: - Shows

    /// Starts a show in a place: the one named, or the current one. A show that plays there is replaced
    /// without putting the lights back in between; the shows of the other places that share a light with
    /// it stop first (spec/rooms.md, section 1). A place no bridge has starts nothing.
    ///
    /// `announce` is false when Siri or a shortcut asked for the show; the system already knows about those.
    func start(_ config: ShowConfig, in placeID: String? = nil, announce: Bool = true) async {
        guard let place = placeID.map({ placeList.place(current($0)) }) ?? selectedGroup else { return }
        let link = link(of: place)
        let targets = lights(in: place)
        guard !targets.isEmpty else { return }
        // The microphone is asked for here, when Play is pressed. A no leaves whatever plays as it was.
        if config.pattern == .sound, !(await microphoneAllowed()) { return }
        // A place that is on its way to the bridge gets there first, so that what is put back or
        // started here comes after it and not before.
        if runs.contains(where: { $0.value.isHandingOver && board.playing(in: $0.key)?.place.bridgeID == place.bridgeID }) {
            await work(on: link).settled()
        }
        startToken += 1
        let token = startToken

        // The place as the show drives it: the lights the app knows, in dot order.
        var driven = place
        driven.lightIDs = targets.map(\.id)
        let plan = board.start(showID: config.id, in: driven, at: Date())
        // A place the bridge carried counts as playing: it stops like any other (section 6). Its
        // lights may still drift, though, and only a command to a light itself ends that.
        var takesDriftingLights = false
        for gone in plan.stopped + [plan.replaced].compactMap({ $0 }) {
            if let run = runs[gone.place.id], run.isCarried {
                takesDriftingLights = true
                if !restoreOnStop {
                    // Nothing is put back, so the lights the new show leaves alone are told to stand.
                    hold(gone.place.lightIDs.filter { !driven.lightIDs.contains($0) }, of: run.config, on: link)
                }
            }
            runs[gone.place.id]?.engine?.stop()
            runs[gone.place.id]?.sceneTask?.cancel()
            runs[gone.place.id] = nil
            link?.queue?.drop(gone.place.commandKeys)
        }
        // Only what waits for this place's lights is dropped; the other places keep their turn.
        link?.queue?.drop(driven.commandKeys)
        let mark = BridgeMark.new()
        marksOfThisRun.insert(mark)
        runs[place.id] = Run(config: config, token: token, mark: mark)
        putBack(plan.putBack, on: link)
        link?.consecutiveFailures = 0
        playbackChanged()
        // A sound that is gone from this device is asked for again; the show does not wait for it.
        askForSound(of: config.id)

        var showOutput: HueShowOutput?
        if let api = link?.api, let queue = link?.queue {
            if !plan.unrecorded.isEmpty {
                // Replacing a show keeps the record, so the lights are not flashed back in between; so
                // does taking lights over from another place. Only what no show drove yet is read.
                let fresh = try? await api.lights()
                guard runs[place.id]?.token == token else { return }
                let unrecorded = Set(plan.unrecorded)
                let found = (fresh ?? targets).filter { unrecorded.contains($0.id) }
                board.record(found, on: place.bridgeID)
                // The show of another device, or a scene of the Hue app, moves these lights.
                takesDriftingLights = takesDriftingLights || found.contains(where: \.drifts)
            }
            showOutput = HueShowOutput(
                lights: targets, groupedLightID: place.groupedLightID, stillingDrift: takesDriftingLights, queue: queue
            )
        }

        let engine = ShowEngine(
            config: config,
            count: targets.count,
            groupAvailable: isDemo || place.groupedLightID != nil,
            tuning: tuning(for: config.id)
        )
        engine.output = showOutput
        if config.pattern == .sound {
            engine.soundSource = { [microphone] in microphone.reading() }
        }
        // The show goes into the place's scene once its first changes have been sent; it never waits
        // for that.
        engine.onFirstFrame = { [weak self] in
            self?.putIntoScene(placeID: place.id, token: token)
        }
        runs[place.id]?.engine = engine
        runs[place.id]?.output = showOutput
        engine.start()
        playbackChanged()
        if showOutput != nil {
            tellAgainLater(placeID: place.id, token: token)
        }
        if announce {
            onShowStarted?(config)
        }
        // Started while the app cannot play (from the watch, Siri or a shortcut, with the app off
        // screen and no sound that keeps it running): the bridge has the show at once, and whoever
        // asked hears how that went.
        if !canPlay {
            await work(on: link).settled()
        }
    }

    // MARK: - Requests from outside the app's screens (Siri, Shortcuts, Spotlight, the watch)

    /// Plays a show and brings its screen up. Waits for the app to be connected first, because the
    /// request may be what launched it. It plays in the current place unless the request names one, which
    /// then becomes the current place; a place the bridge does not have is refused and never replaced by
    /// another (spec/rooms.md, section 4).
    func play(showID: String, placeID: String? = nil) async -> PlayOutcome {
        await bootstrap(for: placeID)
        guard phase == .ready, !needsPairing else { return .notConnected }
        guard let config = show(id: showID) else { return .unknownShow }
        // The bridge may have a room since the app last looked. Only the bridge of the place is asked:
        // another that does not answer keeps nobody waiting.
        if placeID == nil ? targetLights.isEmpty : place(withID: placeID ?? "") == nil {
            if let bridgeID = (placeID.map(current) ?? selectedGroupID).flatMap(PlaceID.bridge), link(bridgeID) != nil {
                await refresh(bridgeID: bridgeID)
            } else {
                await refresh()
            }
        }
        if let placeID {
            guard let named = place(withID: placeID) else {
                // Of a bridge that does not answer nobody can say which places it has.
                let asked = PlaceID.bridge(current(placeID))
                if link(asked)?.state == .needsPairing { return .notConnected }
                let isOutOfReach = asked == nil ? connectionError != nil : link(asked)?.problem != nil
                return isOutOfReach ? .unreachable : .unknownPlace
            }
            select(groupID: named.id)
        }
        guard let place = selectedGroup, !targetLights.isEmpty else {
            return connectionError == nil ? .noLights : .unreachable
        }
        path = [.show(config.id)]
        await start(config, in: place.id, announce: false)
        if config.pattern == .sound, microphoneDenied { return .microphoneDenied }
        return .started(show: config.name, place: isDemo ? nil : name(of: place), lights: targetLights.count)
    }

    /// Opens a show's screen without starting it. False when there is no such show or the app is not set up.
    /// A place that is named and that the bridge has becomes the current one; nothing stops or starts.
    func reveal(showID: String, placeID: String? = nil) async -> Bool {
        await bootstrap(for: placeID)
        guard phase == .ready, show(id: showID) != nil else { return false }
        if let placeID, let place = place(withID: placeID) {
            select(groupID: place.id)
        }
        path = [.show(showID)]
        return true
    }

    /// Stops the show of one place, or with nil every show, and waits until the lights have been put
    /// back, for a caller the system may suspend as soon as it has its answer. Returns the names of the
    /// shows that were stopped, in the order they were started; empty if none played there.
    @discardableResult
    func stopAndSettle(placeID: String? = nil) async -> [String] {
        // The request may be what launched the app, and what the bridge carries is remembered from
        // the run before. That is there without waiting for the bridge.
        beginBootstrap()
        let placeID = placeID.map(current)
        let concerned = links.filter { link in placeID == nil || placeID.flatMap(PlaceID.bridge) == link.id }
        let stopped = sessions.filter { placeID == nil || $0.place.id == placeID }.map(\.show.name)
        guard !stopped.isEmpty else { return [] }
        if let placeID {
            stop(placeID: placeID)
        } else {
            stopAll()
        }
        await bridgeSettled(within: 8)
        await sent(on: concerned, within: 5)
        return stopped
    }

    /// Waits until the commands of these bridges are through, but no longer than `seconds` for all.
    private func sent(on links: [BridgeLink], within seconds: TimeInterval) async {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        for link in links {
            await link.queue?.settle(within: max(deadline - ProcessInfo.processInfo.systemUptime, 0))
        }
    }

    /// Sets how bright a show plays, in percent: the named show, or the one that is playing.
    /// Returns the show's name and the value that was kept, or nil when there is no such show.
    func setBrightness(percent: Int, showID: String?) -> (show: String, percent: Int)? {
        guard let id = showID ?? leadingSession?.show.id, let config = show(id: id) else { return nil }
        var changed = tuning(for: id)
        changed.brightness = Double(percent) / 100
        setTuning(changed, for: id)
        return (config.name, Int((tuning(for: id).brightness * 100).rounded()))
    }

    /// Sets how fast a show plays, in percent of its own pace: the named show, or the one that is playing.
    /// Returns the show's name and the value that was kept, or nil when there is no such show.
    func setSpeed(percent: Int, showID: String?) -> (show: String, percent: Int)? {
        guard let id = showID ?? leadingSession?.show.id, let config = show(id: id) else { return nil }
        var changed = tuning(for: id)
        changed.speed = Double(percent) / 100
        setTuning(changed, for: id)
        return (config.name, Int((tuning(for: id).speed * 100).rounded()))
    }

    /// Stops the show of one place and puts that place's lights back. The other places play on.
    func stop(placeID: String) {
        guard let stopped = board.stop(placeID: current(placeID)) else { return }
        finish(stopped)
        playbackChanged()
    }

    /// Stops the shows of one bridge's places and puts those lights back; the other bridges play on.
    private func stop(bridgeID: String) {
        for entry in board.playing where entry.place.bridgeID == bridgeID {
            stop(placeID: entry.place.id)
        }
    }

    /// Stops every show and puts the lights back.
    func stopAll() {
        let stopped = board.stopAll()
        guard !stopped.isEmpty else { return }
        stopped.forEach(finish)
        playbackChanged()
    }

    /// Stops a show wherever it plays: its steps are no longer the ones on the lights, or it is gone.
    private func stop(showID: String) {
        for entry in board.playing where entry.showID == showID {
            stop(placeID: entry.place.id)
        }
    }

    private func finish(_ stopped: PlaceBoard.Stop) {
        let place = stopped.playing.place
        let link = link(of: place)
        let run = runs[place.id]
        run?.engine?.stop()
        run?.sceneTask?.cancel()
        runs[place.id] = nil
        link?.queue?.drop(place.commandKeys)
        guard let run, run.isCarried || run.isHandingOver, let link else {
            putBack(stopped.putBack, on: link)
            return
        }
        // The bridge has this place, or is being given it at this moment. What ends the show there
        // comes after whatever is under way with the bridge, never before it: a light that is put back
        // and handed over afterwards would drift on with nobody to stop it.
        let records = stopped.putBack
        let scenes = run.written?.scenes ?? [:]
        let work = link.work.add { [weak self] in
            guard let self else { return }
            if self.restoreOnStop {
                // Writing a light's state is what ends the drift in it (section 6).
                self.putBack(records, on: link)
            } else {
                // The drift ends and the lights keep the show's colours.
                await self.stand(place, scenes: scenes, on: link)
            }
        }
        finishing { await work.value }
    }

    /// Queues the commands that put lights of a bridge back the way they were recorded, unless that is
    /// switched off.
    private func putBack(_ recorded: [HueLight], on link: BridgeLink?) {
        guard restoreOnStop, let queue = link?.queue else { return }
        for command in Self.restoreCommands(for: recorded) {
            queue.submit(command)
        }
    }

    /// On iOS the app can only send commands while it is in front. When it leaves, the Hue Bridge
    /// carries the shows on (spec/on-the-bridge.md), and the app takes them over when it is back; a
    /// show the bridge cannot carry pauses. On a Mac the app plays on behind other windows, and this
    /// is never told that the app left the front.
    ///
    /// While the sound of a show is heard, iOS keeps the app running off screen, and then the app goes
    /// on playing the shows itself (spec/show-sound.md, section 3). A show that was paused from the
    /// system's controls carries on when the app is opened again.
    func setForeground(_ isForeground: Bool) {
        if isForeground, !isInFront {
            for id in runs.keys {
                runs[id]?.isPausedByPerson = false
            }
        }
        if isForeground, !isInFront {
            lookBeforeCarryingOn(runs.keys.filter { runs[$0]?.engine?.isPaused == true })
        }
        isInFront = isForeground
        if isForeground {
            links.forEach(askNow)
        }
        playbackChanged()
    }

    /// For an app the system may start without putting it on screen (for Siri, a widget's button, the
    /// watch): until its window says otherwise, it is off screen. Call it before anything else.
    func beginsOffScreen() {
        isInFront = false
    }

    /// A Mac goes to sleep, or wakes: asleep the app cannot go on, so what plays is handed over to the
    /// bridge, and taken over again afterwards (spec/on-the-bridge.md, section 4). A show the bridge
    /// does not take stands still while the Mac sleeps and carries on when it wakes, as before.
    func setAsleep(_ asleep: Bool) {
        isLeaving = asleep
        if !asleep {
            lookBeforeCarryingOn(runs.keys.filter { runs[$0]?.engine?.isPaused == true })
            links.forEach(askNow)
        }
        playbackChanged()
    }

    /// A Mac app is quit in the middle of a show: what the bridge can carry on is handed over to it,
    /// and every other show stops and has its lights put back, as quitting always did. Returns when
    /// that is done, and in any case after `quitBound`.
    func quit() async {
        isLeaving = true
        playbackChanged()
        await bridgeSettled(within: Self.quitBound(places: board.playing.count))
        // Demo mode has no lights to put back; a show that played plays again when the app is back.
        guard !isDemo else { return }
        let rest = board.playing.filter { runs[$0.place.id]?.isCarried != true }
        guard !rest.isEmpty else { return }
        for entry in rest {
            if let stopped = board.stop(placeID: entry.place.id) {
                finish(stopped)
            }
        }
        playbackChanged()
        await bridgeSettled(within: 2)
        await sent(on: links, within: 5)
    }

    /// How long quitting waits for the bridge to take the shows: a recall a second for each place, and
    /// room for a bridge that is slow to answer; never more than eight seconds.
    nonisolated static func quitBound(places: Int) -> TimeInterval {
        min(3 + Double(max(places, 0)), 8)
    }

    /// True while the app can send a show to the lights: it is on screen, or a sound that is heard
    /// keeps it running off screen, and the computer is neither going to sleep nor the app being quit.
    private var canPlay: Bool {
        !isLeaving && (isInFront || soundCarries)
    }

    /// Whether a show that is asked for now would be played by the app itself, and not handed to the
    /// bridge at once.
    var playsHere: Bool { canPlay }

    /// Whether a show can be started although the app cannot play it: the bridge carries it on from
    /// the first moment. Not in demo mode, which has no bridge, and not with the switch off.
    var startsWithoutTheApp: Bool {
        carriesOn && !isDemo && phase == .ready && !needsPairing && links.contains { $0.scenes != nil }
    }

    /// The same for one show. The show that listens is never started without the app: nothing but the
    /// app can play it.
    func startsWithoutTheApp(showID: String) -> Bool {
        guard startsWithoutTheApp, let config = show(id: showID) else { return false }
        return bridgeShow(for: config) != nil
    }

    /// Waits until the app can play, for a request that has just asked the system to bring the app to
    /// the screen; no longer than `seconds`.
    func untilItPlaysHere(within seconds: TimeInterval) async {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while !canPlay, ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// True for a place whose show was to go on without the app and did not: the bridge would not take
    /// it or did not answer, so the show waits, paused, until the app is on screen.
    func waitsForTheApp(placeID: String) -> Bool {
        guard !canPlay, !isDemo, carriesOn, let run = runs[current(placeID)] else { return false }
        return run.staysBehind && run.config.pattern != .sound
    }

    /// Holds the show of one place, and its sound if it is the one that plays, until `carryOn`. The other
    /// places play on. This is what Pause in the system's controls does.
    func pause(placeID: String) {
        let placeID = current(placeID)
        guard runs[placeID] != nil, runs[placeID]?.isPausedByPerson == false else { return }
        runs[placeID]?.isPausedByPerson = true
        playbackChanged()
    }

    /// Lets a show that was paused with `pause` carry on from where it was.
    func carryOn(placeID: String) {
        let placeID = current(placeID)
        guard runs[placeID]?.isPausedByPerson == true else { return }
        runs[placeID]?.isPausedByPerson = false
        lookBeforeCarryingOn([placeID])
        playbackChanged()
    }

    /// Whether the show of a place is held: nothing is sent to its lights until it carries on. Off
    /// screen every show is held unless a sound keeps the app running; the show that listens is held
    /// there in any case, because it listens only while the app is on screen.
    private func isHeld(_ run: Run, soundCarries: Bool) -> Bool {
        if run.isPausedByPerson || run.awaitsLook { return true }
        // The bridge moves these lights, or is about to: nothing of the app's may reach them.
        if run.isCarried || run.isHandingOver || isLeaving { return true }
        if isInFront { return false }
        return !soundCarries || run.config.pattern == .sound
    }

    /// Call after anything that starts, stops, pauses or carries on a show. Brings everything that
    /// depends on what plays up to date: each show's pace, the screen that stays awake, the microphone,
    /// and what the system is told.
    private func playbackChanged() {
        updateSound()
        followWhatTheAppCanDo()
        let soundCarries = soundCarries
        for (id, run) in runs {
            guard let engine = run.engine, let place = board.playing(in: id)?.place else { continue }
            // A bridge's budget is shared: each show paces itself by all the lights that are driven on
            // its own bridge.
            engine.drivenLights = board.lightCount(on: place.bridgeID)
            if isHeld(run, soundCarries: soundCarries) {
                engine.pause()
            } else {
                engine.resume()
            }
        }
        updateIdleTimer()
        updateMicrophone()
        rememberHandOvers()
        lookAfterPlaces()
        let playback = playback
        if playback != reportedPlayback {
            reportedPlayback = playback
            onPlaybackChanged?(playback)
        }
    }

    /// Commands that put lights back the way a snapshot recorded them. Each light is told its colour
    /// and its brightness, also one that was off, and only then is a light that was off switched off:
    /// writing a light's state is what ends the drift in it when the bridge carried the show
    /// (spec/on-the-bridge.md, section 6).
    nonisolated static func restoreCommands(for snapshot: [HueLight]) -> [HueCommand] {
        snapshot.map { light in
            var update = stillUpdate(for: light)
            guard light.isOn else {
                // No explicit transition: some lamps that are faded off with one come back at their lowest level.
                return HueCommand(resource: .light, id: light.id, update: update, then: LightUpdate(on: false))
            }
            update.on = true
            update.durationMs = 400
            return HueCommand(resource: .light, id: light.id, update: update)
        }
    }

    /// The colour and the brightness a light had, without a word about on or off: a light that is off
    /// stays off, and one that drifts stops drifting.
    nonisolated static func stillUpdate(for light: HueLight) -> LightUpdate {
        var update = LightUpdate(brightness: min(max(light.brightness, 1), 100))
        if light.supportsColorTemperature, let mirek = light.mirek {
            update.mirek = mirek
        } else if light.supportsColor, let xy = light.xy {
            update.xy = xy
        }
        return update
    }

    private func commandFailed(_ command: HueCommand, _ error: Error, on link: BridgeLink) {
        for (id, run) in runs where board.playing(in: id)?.place.bridgeID == link.id {
            run.output?.forget(command)
        }
        // A bridge that was disconnected is told to put its lights back; how that goes concerns nobody.
        guard links.contains(where: { $0 === link }) else { return }
        let hueError = error as? HueError
        if hueError == .unauthorized || hueError == .identityChanged {
            abandonShows(on: link)
            fail(link, (hueError ?? .unauthorized).localizedDescription, needsPairing: true)
            return
        }
        link.consecutiveFailures += 1
        // The bridge cannot be reached: every show of its places stops. The other bridges play on.
        if link.consecutiveFailures >= Self.failureLimit, board.playing.contains(where: { $0.place.bridgeID == link.id }) {
            abandonShows(on: link)
            fail(link, L10n.errorBridgeLost, needsPairing: false)
        }
    }

    /// Ends every show on a bridge without trying to restore the lights, because the bridge is not
    /// listening.
    private func abandonShows(on link: BridgeLink) {
        startToken += 1
        // What the bridge carries on does not depend on the app reaching it: those places stay, and
        // are asked about again when the bridge answers. So do the places of the other bridges.
        let kept = Set(board.playing.map(\.place).filter { $0.bridgeID != link.id || runs[$0.id]?.isCarried == true }.map(\.id))
        for (id, run) in runs where !kept.contains(id) {
            run.engine?.stop()
            run.sceneTask?.cancel()
        }
        runs = runs.filter { kept.contains($0.key) }
        board.abandon(keeping: kept)
        link.queue?.clear()
        link.consecutiveFailures = 0
        playbackChanged()
    }

    private func updateIdleTimer() {
        Platform.showIsPlaying(isPlaying, keepAwake: keepAwake)
    }

    // MARK: - A show goes on without the app (spec/on-the-bridge.md)

    /// What the bridge is given for a show, as the person has set it; nil for the show that listens,
    /// which nothing but the app can play.
    private func bridgeShow(for config: ShowConfig) -> BridgeShow? {
        guard config.pattern != .sound else { return nil }
        let tuning = tuning(for: config.id)
        if config.pattern == .timeline {
            return BridgeShow(steps: config.timeline, speedSetting: tuning.speed).tuned(speed: 1, brightness: tuning.brightness)
        }
        return ShowCatalog.onTheBridge[config.id]?.tuned(speed: tuning.speed, brightness: tuning.brightness)
    }

    /// The rooms or zones whose scenes a place uses: its own, or, for all the lights of a bridge, which
    /// has no scene of its own, those of the bridge's rooms, each with the lights the show drives there.
    private func sceneParts(of place: HueGroup) -> [HueGroup] {
        guard place.kind == .home else { return [place] }
        let driven = Set(place.lightIDs)
        return (link(of: place)?.groups ?? []).filter { $0.kind == .room }.compactMap { room in
            var part = room
            part.lightIDs = room.lightIDs.filter(driven.contains)
            return part.lightIDs.isEmpty ? nil : part
        }
    }

    /// Puts the show of a place into the place's scene, with the mark of this start. Called when the
    /// show's first changes have been sent; the show does not wait for it. With the switch off no scene
    /// is made or written.
    private func putIntoScene(placeID: String, token: Int) {
        guard let run = runs[placeID], run.token == token, let entry = board.playing(in: placeID),
              let link = link(of: entry.place), let keeper = link.scenes else { return }
        guard carriesOn else {
            // Nothing is written, but the app looks at what the others write.
            placed(placeID: placeID, token: token)
            return
        }
        guard let show = bridgeShow(for: run.config) else {
            markScenes(of: entry.place, token: token, keeper: keeper)
            return
        }
        let tuning = tuning(for: run.config.id)
        let byID = Dictionary(link.lights.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let parts = sceneParts(of: entry.place).filter { part in part.lightIDs.contains { byID[$0] != nil } }
        // Nothing is known of the lights yet (the app has just started): the show goes in later.
        guard !parts.isEmpty else {
            placed(placeID: placeID, token: token)
            return
        }
        let mark = run.mark
        runs[placeID]?.sceneTask = Task { @MainActor [weak self] in
            defer { self?.placed(placeID: placeID, token: token) }
            var scenes: [String: SceneKeeper.Placed] = [:]
            // What another device put there since the last look is written over knowingly.
            await keeper.refresh(before: parts)
            for part in parts {
                guard !Task.isCancelled else { return .unanswered }
                do {
                    scenes[part.id] = try await keeper.put(show, mark: mark, into: part, lights: part.lightIDs.compactMap { byID[$0] })
                } catch let error as HueError where error.isAboutContent {
                    return .refused
                } catch {
                    return .unanswered
                }
            }
            guard let self, self.runs[placeID]?.token == token, !parts.isEmpty else { return .refused }
            self.runs[placeID]?.written = Run.Written(tuning: tuning, scenes: scenes)
            return .done
        }
    }

    /// Makes sure the show of a place is in its scene as it is set now, and returns the scene of each
    /// room or zone; none when the bridge would not have the show (`answered`) or did not answer. A
    /// show that was put there when it started needs nothing more, unless its speed or brightness was
    /// changed since.
    private func inScene(placeID: String) async -> (scenes: [String: SceneKeeper.Placed]?, answered: Bool) {
        guard let run = runs[placeID] else { return (nil, true) }
        let token = run.token
        if let task = run.sceneTask {
            _ = await task.value
        }
        if let written = runs[placeID]?.written, runs[placeID]?.token == token, written.tuning == tuning(for: run.config.id) {
            return (written.scenes, true)
        }
        guard runs[placeID]?.token == token else { return (nil, true) }
        runs[placeID]?.sceneTask = nil
        putIntoScene(placeID: placeID, token: token)
        guard let task = runs[placeID]?.sceneTask else { return (nil, true) }
        let outcome = await task.value
        guard outcome == .done, runs[placeID]?.token == token else { return (nil, outcome != .unanswered) }
        return (runs[placeID]?.written?.scenes, true)
    }

    /// Call whenever what the app can do may have changed, and whenever a show starts. When the app
    /// cannot keep playing (it left the screen and no sound that is heard keeps it running, the Mac goes
    /// to sleep, the app is quit), every place that plays is handed over to the bridge; when it can play
    /// again, the places the bridge carried are taken over.
    private func followWhatTheAppCanDo() {
        if canPlay {
            for id in runs.keys where runs[id]?.staysBehind == true {
                runs[id]?.staysBehind = false
            }
            if isDemo {
                guard !isBringingDemoBack, runs.values.contains(where: \.wasLeft) else { return }
                isBringingDemoBack = true
                demoWork.add { [weak self] in self?.bringDemoBack() }
                return
            }
            for link in links where !link.isTakingOver && link.askAgain == nil && !carried(on: link).isEmpty {
                link.isTakingOver = true
                link.work.add { [weak self] in await self?.takeOver(link) }
            }
            return
        }
        // A show the person has paused is not handed over, and the show that listens cannot be.
        let leaving = board.playing.map(\.place.id).filter { id in
            guard let run = runs[id], run.engine != nil else { return false }
            return !run.isCarried && !run.isHandingOver && !run.isPausedByPerson && !run.staysBehind && !run.wasLeft
                && run.config.pattern != .sound
        }
        guard !leaving.isEmpty else { return }
        if isDemo, carriesOn {
            // No bridge carries anything there: the show waits, and plays again when the app is back.
            leaving.forEach { runs[$0]?.wasLeft = true }
        } else {
            // Every place goes to its own bridge, and the bridges take theirs at the same time.
            for link in links {
                let own = leaving.filter { board.playing(in: $0)?.place.bridgeID == link.id }
                guard !own.isEmpty, carriesOn, link.scenes != nil else {
                    own.forEach { runs[$0]?.staysBehind = true }
                    continue
                }
                own.forEach { runs[$0]?.isHandingOver = true }
                let work = link.work.add { [weak self] in await self?.handOver(own, to: link) }
                finishing { await work.value }
            }
        }
    }

    /// The places a bridge carries on, in the order they were started.
    private func carried(on link: BridgeLink) -> [PlaceBoard.Playing] {
        board.playing.filter { $0.place.bridgeID == link.id && runs[$0.place.id]?.isCarried == true }
    }

    /// Hands places over to their bridge: for each, the show is in its scene, and the scene is recalled
    /// so that the lights drift through the show's colours by themselves. One recall a place, one a
    /// second for the bridge. A place the bridge does not take stays with the app and pauses.
    private func handOver(_ placeIDs: [String], to link: BridgeLink) async {
        guard let queue = link.queue, let keeper = link.scenes else {
            for id in placeIDs where runs[id]?.isHandingOver == true {
                runs[id]?.isHandingOver = false
                runs[id]?.staysBehind = true
            }
            playbackChanged()
            return
        }
        // Nothing of the app's may reach these lights once the bridge has them: a command to a light
        // ends the drift in it. What waits is dropped, and what is on its way arrives first.
        let keys = placeIDs.reduce(into: Set<String>()) { keys, id in
            keys.formUnion(board.playing(in: id)?.place.commandKeys ?? [])
        }
        queue.drop(keys)
        await queue.quiet(keys, within: 1)

        // Another device may have started a show here in the last moments: recalling the scene would start
        // the wrong show over the other's (section 9).
        if placeIDs.contains(where: { runs[$0]?.written != nil || runs[$0]?.remembered != nil }), let scenes = try? await keeper.look() {
            for placeID in placeIDs where runs[placeID]?.isHandingOver == true && decide(placeID: placeID, scenes: scenes)?.givesWay == true {
                giveWay(placeID: placeID, on: link)
            }
        }
        var answers = true
        var refused = false
        var took = false
        for placeID in placeIDs {
            guard let run = runs[placeID], run.isHandingOver, let entry = board.playing(in: placeID) else { continue }
            // The app is back, or the bridge is out of reach: the places that are left stay here.
            guard answers, !canPlay else {
                runs[placeID]?.isHandingOver = false
                runs[placeID]?.staysBehind = !answers
                continue
            }
            let token = run.token
            let parts = sceneParts(of: entry.place)
            let place = await inScene(placeID: placeID)
            guard let scenes = place.scenes, !parts.isEmpty else {
                if runs[placeID]?.token == token {
                    runs[placeID]?.isHandingOver = false
                    runs[placeID]?.staysBehind = true
                    refused = true
                    answers = place.answered
                }
                continue
            }
            var taken: [String: SceneKeeper.Placed] = [:]
            for part in parts {
                guard let placed = scenes[part.id] else { continue }
                do {
                    try await keeper.handOver(placed.sceneID)
                    taken[part.id] = placed
                } catch let error as HueError where error.isAboutContent {
                    refused = true
                } catch {
                    refused = true
                    answers = false
                    break
                }
            }
            // Stopped or replaced while the bridge was asked: whatever ended the show there comes
            // after this (see `finish`), and ends the drift as well.
            guard runs[placeID]?.token == token else { continue }
            if entry.place.kind == .home, !taken.isEmpty {
                becomeRooms(placeID: placeID, rooms: parts, taken: taken, on: link)
                took = true
            } else if let placed = taken[placeID] {
                runs[placeID]?.isHandingOver = false
                runs[placeID]?.isCarried = true
                runs[placeID]?.mark = placed.mark
                took = true
            } else {
                runs[placeID]?.isHandingOver = false
                runs[placeID]?.staysBehind = true
            }
        }
        if refused {
            refusedBridges.insert(link.id)
        } else if took {
            refusedBridges.remove(link.id)
        }
        if storage.refusedBridges != refusedBridges {
            storage.refusedBridges = refusedBridges
        }
        playbackChanged()
    }

    /// A place that is all the lights of a bridge was handed over as its rooms, and from now on it is
    /// its rooms: each is a place of its own that plays that show, with the records of its own lights
    /// (section 4). A light that is in no room is put back, since nothing would carry it; so is a room
    /// the bridge did not take.
    private func becomeRooms(placeID: String, rooms: [HueGroup], taken: [String: SceneKeeper.Placed], on link: BridgeLink) {
        guard let whole = runs[placeID], let orphans = board.split(placeID: placeID, into: rooms) else { return }
        whole.engine?.stop()
        runs[placeID] = nil
        putBack(orphans, on: link)
        for room in rooms {
            startToken += 1
            var run = Run(config: whole.config, token: startToken, mark: taken[room.id]?.mark ?? whole.mark)
            if let placed = taken[room.id] {
                run.isCarried = true
                run.written = Run.Written(tuning: whole.written?.tuning ?? tuning(for: whole.config.id), scenes: [room.id: placed])
            }
            runs[room.id] = run
        }
        for room in rooms where taken[room.id] == nil {
            if let stopped = board.stop(placeID: room.id) {
                finish(stopped)
            }
        }
    }

    /// A show of demo mode that was playing when the app was left plays again, from its beginning.
    private func bringDemoBack() {
        defer { isBringingDemoBack = false }
        guard canPlay, isDemo else { return }
        for id in board.playing.map(\.place.id) where runs[id]?.wasLeft == true {
            replay(placeID: id, lights: nil, stillingDrift: false)
        }
        playbackChanged()
    }

    /// The app can play again: it asks a bridge about the places it handed over there and decides for each
    /// (section 5). Two requests for the bridge, whatever the number of places.
    private func takeOver(_ link: BridgeLink) async {
        defer { link.isTakingOver = false }
        guard canPlay else { return }
        let carried = carried(on: link)
        guard !carried.isEmpty, let api = link.api, let queue = link.queue, let keeper = link.scenes else { return }
        let scenes: [HueScene]
        let fresh: [HueLight]
        do {
            scenes = try await keeper.all()
            fresh = try await api.lights()
        } catch {
            // The bridge cannot be reached: the places stay as they are shown, playing on the bridge,
            // and are asked about again later.
            askAgainLater(link)
            return
        }
        link.unanswered = 0
        let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in carried {
            let placeID = entry.place.id
            // Stopped or replaced while the bridge was asked.
            guard canPlay, let run = runs[placeID], run.isCarried, board.playing(in: placeID) != nil else { continue }
            let own = SceneKeeper.own(of: entry.place.localID, among: scenes)
            let lightIDs = Set(entry.place.lightIDs)
            let otherDrifts = scenes.contains { scene in
                scene.id != own?.id && scene.drifts && !lightIDs.isDisjoint(with: scene.lightIDs)
            }
            let decision = TakeOver.decide(
                mark: run.mark,
                scene: own.map { TakeOver.Scene(appdata: $0.appdata, active: $0.active) },
                otherDrifts: otherDrifts,
                lights: entry.place.lightIDs.map { id in
                    let light = byID[id]
                    return TakeOver.Light(isOn: light?.isOn ?? false, drifts: light?.drifts ?? false, canDrift: light?.canDrift ?? false)
                }
            )
            switch decision {
            case .playing:
                // The show plays again as it is written, from its beginning, and counts as having
                // played all along: its place, its start and the records of its lights stay.
                replay(placeID: placeID, lights: entry.place.lightIDs.compactMap { byID[$0] }, stillingDrift: true)
            case .over(let still):
                // Someone has used the lights since. The ones that still drift are given what they had
                // before the show, without being switched on or off; the others are what someone chose.
                let records = Dictionary(board.records(of: entry.place).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for position in still where entry.place.lightIDs.indices.contains(position) {
                    let id = entry.place.lightIDs[position]
                    guard let was = records[id] ?? byID[id] else { continue }
                    queue.submit(HueCommand(resource: .light, id: id, update: Self.stillUpdate(for: was)))
                }
                // The record is forgotten. The scene stays.
                run.engine?.stop()
                runs[placeID] = nil
                board.forget(placeID: placeID)
            }
        }
        playbackChanged()
    }

    /// Plays the show of a place again from its beginning, as the app does when it is back: the place,
    /// the time the show was started and the records of its lights stay as they are.
    private func replay(placeID: String, lights known: [HueLight]?, stillingDrift: Bool) {
        guard let old = runs[placeID], let entry = board.playing(in: placeID) else { return }
        old.engine?.stop()
        startToken += 1
        let token = startToken
        let targets = known ?? lights(in: entry.place)
        var run = Run(config: old.config, token: token, mark: old.mark)
        run.written = old.written
        run.isPlaced = old.written != nil
        marksOfThisRun.insert(old.mark)
        var output: HueShowOutput?
        let link = link(of: entry.place)
        if let queue = link?.queue {
            queue.drop(entry.place.commandKeys)
            output = HueShowOutput(lights: targets, groupedLightID: entry.place.groupedLightID, stillingDrift: stillingDrift, queue: queue)
        }
        let engine = ShowEngine(
            config: old.config,
            count: max(targets.count, entry.place.lightIDs.count),
            groupAvailable: isDemo || entry.place.groupedLightID != nil,
            tuning: tuning(for: old.config.id)
        )
        engine.output = output
        if run.written == nil {
            engine.onFirstFrame = { [weak self] in
                self?.putIntoScene(placeID: placeID, token: token)
            }
        }
        run.engine = engine
        run.output = output
        runs[placeID] = run
        link?.consecutiveFailures = 0
        engine.start()
    }

    // MARK: - Two devices, one room (spec/on-the-bridge.md, section 9)

    /// Says that a show started in a place for the show that listens, which goes into no scene: the
    /// scenes the place has already get this start's mark, and none is made.
    private func markScenes(of place: HueGroup, token: Int, keeper: SceneKeeper) {
        guard let run = runs[place.id] else { return }
        let parts = sceneParts(of: place)
        let mark = run.mark
        let tuning = tuning(for: run.config.id)
        runs[place.id]?.sceneTask = Task { @MainActor [weak self] in
            defer { self?.placed(placeID: place.id, token: token) }
            var scenes: [String: SceneKeeper.Placed] = [:]
            for part in parts where !Task.isCancelled {
                if let placed = try? await keeper.mark(mark, in: part) {
                    scenes[part.id] = placed
                }
            }
            guard let self, self.runs[place.id]?.token == token else { return .refused }
            self.runs[place.id]?.written = Run.Written(tuning: tuning, scenes: scenes)
            return .refused
        }
    }

    /// The show of a place is in its scene, or has turned out not to go into one: from now on the app
    /// looks whether another device starts one on the same lights, and looks at once.
    private func placed(placeID: String, token: Int) {
        guard runs[placeID]?.token == token, runs[placeID]?.isPlaced == false else { return }
        runs[placeID]?.isPlaced = true
        lookNow(link(of: board.playing(in: placeID)?.place))
    }

    /// The places of a bridge that the app plays itself, or that are paused, and whose show is where the
    /// other devices can see it.
    private func watched(on link: BridgeLink) -> [String] {
        board.playing.filter { $0.place.bridgeID == link.id }.map(\.place.id).filter { id in
            guard let run = runs[id] else { return false }
            return run.engine != nil && run.isPlaced && !run.isCarried && !run.isHandingOver
        }
    }

    /// Keeps looking at the scenes of every bridge the app plays on, and stops where it plays no longer.
    private func lookAfterPlaces() {
        guard !isDemo else { return }
        for link in links where link.watch == nil && !watched(on: link).isEmpty {
            link.watch = Task { @MainActor [weak self, weak link] in
                while !Task.isCancelled {
                    guard let model = self, let bridge = link, !model.watched(on: bridge).isEmpty else { break }
                    let asked = ProcessInfo.processInfo.systemUptime
                    await model.lookAround(bridge)
                    // A bridge that takes long to answer is asked less often.
                    let pause = max(model.lookInterval, (ProcessInfo.processInfo.systemUptime - asked) * 4)
                    guard !Task.isCancelled else { return }
                    await Self.rest(pause)
                }
                if !Task.isCancelled {
                    link?.watch = nil
                }
            }
        }
    }

    private nonisolated static func rest(_ seconds: TimeInterval) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1_000)))
    }

    /// The next look is due at once, not in its turn.
    private func lookNow(_ link: BridgeLink?) {
        guard !isDemo, let link else { return }
        link.watch?.cancel()
        link.watch = nil
        lookAfterPlaces()
    }

    /// Places that waited are about to carry on: first the app looks whether another device has taken the
    /// lights meanwhile. Until then nothing is sent to them.
    private func lookBeforeCarryingOn(_ placeIDs: [String]) {
        guard !isDemo else { return }
        var bridges: [BridgeLink] = []
        for id in placeIDs {
            guard let run = runs[id], run.engine != nil, run.isPlaced, !run.isCarried, !run.isHandingOver,
                  let link = link(of: board.playing(in: id)?.place) else { continue }
            runs[id]?.awaitsLook = true
            if !bridges.contains(where: { $0 === link }) {
                bridges.append(link)
            }
        }
        bridges.forEach(lookNow)
    }

    private func link(of place: HueGroup?) -> BridgeLink? {
        place.flatMap { link(of: $0) }
    }

    /// One look at a bridge's scenes, for every place that plays there.
    private func lookAround(_ link: BridgeLink) async {
        guard let keeper = link.scenes else { return }
        let places = watched(on: link).compactMap { id in runs[id].map { (id: id, token: $0.token) } }
        // A look that fails changes nothing; the next one follows in its time.
        let scenes = try? await keeper.look()
        guard !Task.isCancelled else { return }
        var changed = false
        for place in places where runs[place.id]?.token == place.token {
            if runs[place.id]?.awaitsLook == true {
                runs[place.id]?.awaitsLook = false
                changed = true
            }
            guard let scenes, runs[place.id]?.isCarried == false, runs[place.id]?.isHandingOver == false,
                  let decision = decide(placeID: place.id, scenes: scenes) else { continue }
            runs[place.id]?.remembered = decision.remembered
            if decision.givesWay {
                giveWay(placeID: place.id, on: link)
                changed = true
            }
        }
        if changed {
            playbackChanged()
        }
    }

    private func decide(placeID: String, scenes: [HueScene]) -> TwoDevices.Decision? {
        guard let run = runs[placeID], let place = board.playing(in: placeID)?.place else { return nil }
        let groups = Set(sceneParts(of: place).map(\.localID))
        let written = Dictionary((run.written?.scenes ?? [:]).values.map { ($0.sceneID, $0.mark) }, uniquingKeysWith: { first, _ in first })
        return TwoDevices.decide(
            written: written, marksOfThisRun: marksOfThisRun, remembered: run.remembered, scenes: scenes, lights: Set(place.lightIDs),
            ownScenes: Set(scenes.filter { $0.isOwn && groups.contains($0.groupID) }.map(\.id))
        )
    }

    /// The show of a place ends because another device has started one there. The lights are the other
    /// show's now: nothing more is sent to them, none is put back, and no scene is touched.
    private func giveWay(placeID: String, on link: BridgeLink) {
        guard let run = runs[placeID], let place = board.playing(in: placeID)?.place else { return }
        let name = placeList.nameAlone(place)
        run.engine?.stop()
        run.sceneTask?.cancel()
        runs[placeID] = nil
        link.queue?.drop(place.commandKeys)
        board.forget(placeID: placeID)
        tell(L10n.playingGaveWay(name))
    }

    /// Once, some seconds after a show was started: every light is told again what the show last told it,
    /// in case the device that gave way had sent a last colour.
    private func tellAgainLater(placeID: String, token: Int) {
        let seconds = repeatAfter
        Task { @MainActor [weak self] in
            await Self.rest(seconds)
            guard let self, let run = self.runs[placeID], run.token == token, !run.isCarried, !run.isHandingOver,
                  let engine = run.engine, engine.isRunning, !engine.isPaused else { return }
            run.output?.tellAgain()
        }
    }

    /// A bridge did not answer when it was asked about the places it carries. It is asked again:
    /// soon at first, then every minute, for as long as the app can play.
    private func askAgainLater(_ link: BridgeLink) {
        link.unanswered += 1
        let seconds = link.unanswered == 1 ? 3 : link.unanswered == 2 ? 10 : link.unanswered == 3 ? 30 : 60
        link.askAgain?.cancel()
        link.askAgain = Task { @MainActor [weak self, weak link] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, let link else { return }
            link.askAgain = nil
            self.playbackChanged()
        }
    }

    /// Something happened that makes it worth asking at once: the app came back to the screen, or the
    /// Mac woke.
    private func askNow(_ link: BridgeLink) {
        link.askAgain?.cancel()
        link.askAgain = nil
        link.unanswered = 0
    }

    /// Puts back on the board what the app handed over in an earlier run: the bridges have carried those
    /// shows on since. They are shown as playing on the bridge until their bridge was asked about them.
    private func resumeHandOvers() {
        for record in savedHandOvers.sorted(by: { $0.startedAt < $1.startedAt }) {
            let link = isDemo ? nil : link(record.bridgeID)
            guard isDemo ? record.bridgeID == HandOver.demo : link != nil else { continue }
            guard let config = show(id: record.showID), config.pattern != .sound else {
                // The show is gone from this device, so nothing can play it again: it ends here.
                if let link {
                    let work = link.work.add { [weak self] in
                        guard let self else { return }
                        if self.restoreOnStop {
                            self.putBack(record.lights, on: link)
                        } else {
                            await self.stand(record.place, scenes: [:], on: link)
                        }
                    }
                    finishing { await work.value }
                }
                continue
            }
            guard board.resume(
                PlaceBoard.Playing(place: record.place, showID: record.showID, startedAt: record.startedAt), records: record.lights
            ) else { continue }
            startToken += 1
            var run = Run(config: config, token: startToken, mark: record.mark)
            if isDemo {
                run.wasLeft = true
            } else {
                run.isCarried = true
                if let replaced = record.replaced {
                    link?.scenes?.remember(replaced, in: record.place.localID)
                }
            }
            runs[record.place.id] = run
        }
        playbackChanged()
    }

    /// Writes down which places the bridges carry, so that a later run of the app finds them. In demo
    /// mode, where no bridge carries anything: the places whose shows were playing when the app was
    /// left. On the device only: not synced, and not in a backup.
    private func rememberHandOvers() {
        // Before the app has looked at what it remembered there is nothing to write over it.
        guard phase != .launching else { return }
        var records: [HandOver] = []
        for entry in board.playing {
            guard let run = runs[entry.place.id], isDemo ? run.wasLeft : run.isCarried else { continue }
            records.append(HandOver(
                bridgeID: isDemo ? HandOver.demo : entry.place.bridgeID, place: entry.place, showID: entry.showID, mark: run.mark,
                startedAt: entry.startedAt, lights: board.records(of: entry.place),
                replaced: isDemo ? nil : link(of: entry.place)?.scenes?.replaced[entry.place.localID]
            ))
        }
        guard records != savedHandOvers else { return }
        savedHandOvers = records
        storage.handOvers = records
    }

    /// Ends the drift in a place without putting its lights back: its scene is recalled as it stands,
    /// and the lights keep the show's colours (section 6).
    private func stand(_ place: HueGroup, scenes: [String: SceneKeeper.Placed], on link: BridgeLink) async {
        guard let keeper = link.scenes else { return }
        for part in sceneParts(of: place) {
            var sceneID = scenes[part.id]?.sceneID
            if sceneID == nil {
                sceneID = (try? await keeper.scene(of: part))?.id
            }
            if let sceneID {
                try? await keeper.stand(sceneID)
            }
        }
    }

    /// Tells lights that may drift to stay as they are: a command to a light ends the drift in it, and
    /// this one says nothing but the brightness the show has on the bridge.
    private func hold(_ lightIDs: [String], of config: ShowConfig, on link: BridgeLink?) {
        guard let queue = link?.queue, let show = bridgeShow(for: config) else { return }
        let level = SceneContent.percent(show.meanBrightness)
        for id in lightIDs {
            queue.submit(HueCommand(resource: .light, id: id, update: LightUpdate(brightness: level)))
        }
    }

    /// What is under way with a bridge about carrying shows on; with nil, in demo mode.
    private func work(on link: BridgeLink?) -> WorkLine { link?.work ?? demoWork }

    /// Waits until everything that is under way with the bridges about carrying shows on is done: a
    /// place handed over, taken over, or its drift ended. With `seconds`, no longer than that.
    func bridgeSettled(within seconds: TimeInterval? = nil) async {
        guard let seconds else {
            // The bridges work side by side; whichever is waited for first, all are done at the end.
            for line in links.map(\.work) + [demoWork] {
                await line.settled()
            }
            return
        }
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        let done = Flag()
        let waiting = Task { @MainActor [weak self] in
            await self?.bridgeSettled()
            done.isSet = true
        }
        while !done.isSet, ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        waiting.cancel()
    }

    #if DEBUG
    /// For tests: whether the show of a place is where the app looks after it (section 9).
    func isLookedAfter(placeID: String) -> Bool {
        runs[current(placeID)]?.remembered != nil
    }

    /// For tests: waits until the show of a place is in its scene, or the bridge would not have it.
    func sceneSettled(placeID: String) async {
        _ = await runs[current(placeID)]?.sceneTask?.value
    }

    /// Shows a place as one the bridge carries on, for the app's pictures in demo mode, where no bridge
    /// carries anything (see `PictureArguments`). Nothing is remembered of it beyond this run.
    func showAsCarried(showID: String, in placeID: String) {
        guard isDemo, let config = show(id: showID), config.pattern != .sound,
              let place = groups.first(where: { $0.id == placeID }) else { return }
        if let playing = board.stop(placeID: placeID) {
            finish(playing)
        }
        guard board.resume(PlaceBoard.Playing(place: place, showID: showID, startedAt: Date()), records: []) else { return }
        startToken += 1
        var run = Run(config: config, token: startToken, mark: BridgeMark.new())
        run.isCarried = true
        runs[placeID] = run
        playbackChanged()
    }

    /// Shows Settings as it is after a bridge could not carry a show on, for the app's pictures in demo
    /// mode.
    func showCarryOnRefused() {
        guard isDemo else { return }
        refusedBridges.insert(HandOver.demo)
    }
    #endif

    // MARK: - The sound of a show (spec/show-sound.md)

    /// What a show keeps about the audio file it was given; nil when it was given none. The show that
    /// listens never has one: it would hear itself.
    func sound(for showID: String) -> ShowSound? {
        guard show(id: showID)?.pattern != .sound else { return nil }
        return sounds[showID]
    }

    /// What a show has for a sound and how it is set: the file it was given, or the sound a built-in
    /// show came with (spec/show-sound.md, section 5).
    func soundSetting(for showID: String) -> SoundSetting {
        guard let config = show(id: showID), config.pattern != .sound else { return SoundSetting() }
        let changed = builtInSounds[showID] ?? BuiltInSoundSetting()
        return SoundSetting(
            own: sounds[showID], cameWithApp: BuiltInSounds.of(showID), isOff: changed.isOff, cameWithAppVolume: changed.volume
        )
    }

    /// True where a show can be given a sound: not on an Apple TV, which has the sounds that iCloud
    /// brings, and never the show that listens.
    func canHaveSound(_ config: ShowConfig) -> Bool {
        soundLibrary != nil && soundOutput != nil && changesSounds && config.pattern != .sound
    }

    /// The show has a sound that cannot be played any more: the copy is gone or damaged. The show plays
    /// silently, and its screen says so. A built-in show does not fall back to the sound it came with:
    /// the person chose another.
    func soundIsMissing(for showID: String) -> Bool {
        if brokenSounds.contains(showID) { return true }
        guard let sound = sound(for: showID), let soundLibrary else { return false }
        return !soundLibrary.holds(sound)
    }

    /// The switch "Play sounds with shows" (spec/show-sound.md, section 5). It belongs to this device.
    func setPlaysSounds(_ value: Bool) {
        guard value != playsSounds else { return }
        playsSounds = value
        storage.playsSounds = value
        playbackChanged()
    }

    /// Switches the sound of a built-in show off or on. Whichever sound it has is left as it is.
    func setSoundOn(_ on: Bool, for showID: String) {
        guard changesSounds, BuiltInSounds.of(showID) != nil, on == soundSetting(for: showID).isOff else { return }
        change(builtInSoundOf: showID) { $0.isOff = !on }
        if on {
            brokenSounds.remove(showID)
        }
        playbackChanged()
        if !on {
            soundSync?.noteOff(for: showID)
        } else if let own = sounds[showID], let shared = own.shared ?? soundLibrary?.measured(own)?.shared {
            perhapsSent.insert(showID)
            soundSync?.noteSet(shared, for: showID)
        } else {
            soundSync?.noteCameWithApp(for: showID)
        }
        syncSounds()
    }

    /// Switches a show's sound off or on for this device alone. The sound itself, and what the person's other
    /// devices do with it, stay as they are.
    func setSilencedHere(_ silenced: Bool, for showID: String) {
        guard silenced != silencedShows.contains(showID) else { return }
        if silenced {
            silencedShows.insert(showID)
        } else {
            silencedShows.remove(showID)
            brokenSounds.remove(showID)
        }
        storage.silencedShows = silencedShows
        playbackChanged()
    }

    private func change(builtInSoundOf showID: String, _ body: (inout BuiltInSoundSetting) -> Void) {
        var setting = builtInSounds[showID] ?? BuiltInSoundSetting()
        body(&setting)
        setting = setting.clamped
        builtInSounds[showID] = setting == BuiltInSoundSetting() ? nil : setting
        storage.builtInSounds = builtInSounds
    }

    /// The show whose sound plays now, or would if it were not paused.
    var soundingShowID: String? { director.cue?.showID }

    /// Makes an audio file the person picked the sound of a show: the file is copied into the app's own
    /// storage, so the original can be moved or deleted. A file that is too large or that this device
    /// cannot play is refused, and nothing changes.
    func setSound(from file: URL, for showID: String) async -> SoundOutcome {
        guard changesSounds, let soundLibrary, let soundOutput, let config = show(id: showID), config.pattern != .sound else { return .unplayable }
        let adopted: ShowSound
        do {
            // A large file from another volume takes a moment to copy; the screens stay free meanwhile.
            adopted = try await Task.detached { try soundLibrary.adopt(file, for: showID) }.value
        } catch SoundLibrary.Refusal.tooLarge {
            return .tooLarge
        } catch {
            return .unplayable
        }
        guard await soundOutput.canPlay(soundLibrary.url(for: adopted)) else {
            soundLibrary.discard(adopted)
            return .unplayable
        }
        var kept = adopted
        // A new file for a show keeps the volume the show had.
        kept.volume = soundSetting(for: showID).volume
        let before = sounds[showID]
        sounds[showID] = kept
        if let before {
            soundLibrary.discard(before)
        }
        // Whoever picks a file for a show wants to hear it.
        if soundSetting(for: showID).isOff {
            change(builtInSoundOf: showID) { $0.isOff = false }
        }
        brokenSounds.remove(showID)
        soundLibrary.save(sounds)
        // The person has chosen: a sound that was still to be fetched for this show is no longer wanted.
        forgetSoundOffer(for: showID)
        playbackChanged()
        if let shared = kept.shared {
            soundSync?.noteSet(shared, for: showID)
        }
        syncSounds()
        return .added
    }

    /// Takes the file a show was given away and deletes the copy. A built-in show then has the sound it
    /// came with again, as it came.
    func removeSound(for showID: String) {
        guard changesSounds else { return }
        if BuiltInSounds.of(showID) != nil {
            // Also a file that has not arrived from iCloud yet.
            guard sounds[showID] != nil || soundSync?.sound(for: showID) != nil else { return }
            soundSync?.noteCameWithApp(for: showID, instead: sounds[showID]?.sum)
            goBackToBuiltInSound(of: showID)
        } else {
            dropSound(for: showID, noted: true)
        }
        syncSounds()
    }

    /// A built-in show has the sound it came with again, at full volume and switched on.
    private func goBackToBuiltInSound(of showID: String) {
        change(builtInSoundOf: showID) { $0 = BuiltInSoundSetting() }
        brokenSounds.remove(showID)
        awaitedSounds[showID] = nil
        dropSound(for: showID, noted: false)
        playbackChanged()
    }

    /// Takes a show's sound away from this device. `noted` when the person did it here, which the other
    /// devices are told; not when it only follows what was done on another.
    private func dropSound(for showID: String, noted: Bool) {
        if noted {
            soundSync?.noteRemoved(for: showID)
        }
        guard let sound = sounds.removeValue(forKey: showID) else { return }
        brokenSounds.remove(showID)
        // The player lets go of the file first.
        playbackChanged()
        soundLibrary?.discard(sound)
        soundLibrary?.save(sounds)
    }

    /// From 0 to 1; acts at once on a sound that plays. A sound turned down to nothing is not playing,
    /// and turned up again it starts from its beginning.
    func setSoundVolume(_ volume: Double, for showID: String) {
        guard changesSounds else { return }
        guard var sound = sounds[showID] else {
            // The sound a built-in show came with has its volume on this device only.
            if BuiltInSounds.of(showID) != nil {
                change(builtInSoundOf: showID) { $0.volume = volume }
                playbackChanged()
            }
            return
        }
        sound.volume = volume
        sound = sound.clamped
        guard sound != sounds[showID] else { return }
        sounds[showID] = sound
        soundLibrary?.save(sounds)
        playbackChanged()
        // The entry of a sound that is switched off says that and nothing else.
        if !soundSetting(for: showID).isOff, let shared = sound.shared {
            soundSync?.noteSet(shared, for: showID)
        }
        // A slider tells of every step on its way; the other devices hear of where it came to rest.
        syncSoundsSoon()
    }

    /// The sound that is heard with a show: the file it was given, if the copy is there and plays, or
    /// the sound it came with. Nil when none is heard: it has none, it is switched off here or in
    /// Settings, or it is turned down to nothing. Everything that treats a show with a sound differently
    /// goes by this.
    private func heardSound(for config: ShowConfig) -> SoundDirector.Sound? {
        let setting = soundSetting(for: config.id)
        guard setting.isHeard(playsSounds: playsSounds), !brokenSounds.contains(config.id), !silencedShows.contains(config.id) else { return nil }
        if let own = setting.own {
            guard let soundLibrary, soundLibrary.holds(own) else { return nil }
            return SoundDirector.Sound(url: soundLibrary.url(for: own), volume: own.volume)
        }
        // The person gave the show another sound, which is on its way from iCloud and joins when it is here.
        guard awaitedSounds[config.id] == nil, let url = setting.cameWithApp?.url else { return nil }
        return SoundDirector.Sound(url: url, volume: setting.cameWithAppVolume)
    }

    /// True while a sound is heard, which on iOS keeps the app running off screen. A sound that is
    /// switched off or turned down to nothing is not played at all, so that silence never keeps the app
    /// running.
    private var soundCarries: Bool {
        guard let cue = director.cue, !cue.isPaused else { return false }
        return soundOutput?.isSounding ?? false
    }

    /// Brings the player up to date with what plays: one sound at a time, that of the show started last
    /// among those that have one that is heard.
    private func updateSound() {
        guard let soundOutput else { return }
        // Off screen no sound begins, unless one that is heard already keeps the app running: the system
        // would not let it, and the show is the bridge's at once (spec/on-the-bridge.md, section 4).
        let mayBegin = isInFront || soundCarries
        let current = director.cue
        let candidates = sessions.map { session in
            // A sound does not go with a show the bridge carries on. When the app takes the show over
            // again, its sound starts as at any start.
            var sound = session.isOnBridge || session.isLeaving ? nil : heardSound(for: session.show)
            if !mayBegin, current?.placeID != session.place.id || current?.startedAt != session.startedAt || current?.url != sound?.url {
                sound = nil
            }
            return SoundDirector.Candidate(
                placeID: session.place.id,
                place: session.place.name,
                showID: session.show.id,
                showName: session.show.name,
                startedAt: session.startedAt,
                isPaused: (runs[session.place.id]?.isPausedByPerson ?? false),
                sound: sound
            )
        }
        for step in director.follow(candidates) {
            switch step {
            case .play(let cue):
                soundOutput.play(cue.url, volume: cue.volume, title: cue.title, place: cue.place)
            case .pause:
                soundOutput.pause()
            case .resume:
                soundOutput.resume()
            case .volume(let volume):
                soundOutput.setVolume(volume)
            case .describe(let title, let place):
                soundOutput.describe(title: title, place: place)
            case .stop:
                soundOutput.stop()
            }
        }
    }

    private func soundEvent(_ event: ShowSoundEvent) {
        guard let cue = director.cue else { return }
        switch event {
        case .soundingChanged:
            // Off screen the shows carry on for as long as the sound does.
            playbackChanged()
        case .failed:
            // The show plays on without its sound, and its screen says that the sound is missing.
            brokenSounds.insert(cue.showID)
            playbackChanged()
        case .pauseAsked:
            pause(placeID: cue.placeID)
        case .playAsked:
            if cue.isPaused {
                carryOn(placeID: cue.placeID)
            } else {
                // The system had taken the sound away (another app played); the person wants it back.
                soundOutput?.resume()
            }
        case .toggleAsked:
            soundEvent(cue.isPaused || soundOutput?.isSounding == false ? .playAsked : .pauseAsked)
        case .stopAsked:
            stop(placeID: cue.placeID)
        }
    }

    // MARK: - Sounds in iCloud (spec/show-sound.md, section 4)

    /// True in an app that keeps the sounds of shows in the person's iCloud, whatever the switch says.
    var syncsSounds: Bool { soundSync != nil }

    /// True while a sound that is added here goes to the person's other devices: the app keeps sounds
    /// in iCloud, the switch is on, and the device is signed in.
    var soundsGoToCloud: Bool { soundSync != nil && keepsShowsInCloud && cloudAccountAvailable }

    /// The name of the sound a show has on the person's other devices and that is not on this one yet:
    /// its file is on the way from iCloud. Nil when there is none, or it is here.
    func awaitedSound(for showID: String) -> String? {
        guard show(id: showID)?.pattern != .sound else { return nil }
        return awaitedSounds[showID]
    }

    /// Whether a show is one of this device's that can have a sound. The sound of a show that has not
    /// arrived yet waits for it.
    private func takesSound(showID: String) -> Bool {
        guard let config = show(id: showID) else { return false }
        return config.pattern != .sound
    }

    /// What this device has: for each show the sum and size of the copy that is here, and the name and
    /// volume it is kept with.
    private var heldSounds: [String: SoundLedger.Sound] {
        guard let soundLibrary else { return [:] }
        return sounds.compactMapValues { soundLibrary.holds($0) ? $0.shared : nil }
    }

    /// Takes in what the person's other devices did to the sounds of shows, hands on what was done
    /// here, and starts whatever has to be fetched, sent or deleted. None of that is waited for, and
    /// when any of it fails the sound simply stays as it is on this device until the next time.
    func syncSounds() {
        soundSyncSoon?.cancel()
        soundSyncSoon = nil
        guard let soundSync, let soundLibrary, !holdsPictureShow else { return }
        // A copy from before sums were kept is measured first: until then nobody can tell whether it
        // is the file the other devices have.
        let unmeasured = sounds.filter { $0.value.sum == nil && !unmeasurable.contains($0.value.file) && soundLibrary.holds($0.value) }
        guard unmeasured.isEmpty else {
            measure(unmeasured)
            return
        }
        let work = soundSync.merge(
            held: heldSounds, own: Set(sounds.keys), off: Set(builtInSounds.filter(\.value.isOff).keys),
            knows: { takesSound(showID: $0) }
        )
        for id in work.remove {
            dropSound(for: id, noted: false)
        }
        for id in work.goBack {
            goBackToBuiltInSound(of: id)
        }
        for id in work.switchOff.union(work.switchOn) {
            change(builtInSoundOf: id) { $0.isOff = work.switchOff.contains(id) }
        }
        for (id, described) in work.describe {
            guard var sound = sounds[id] else { continue }
            sound.name = described.name
            sound.volume = described.volume
            sounds[id] = sound.clamped
        }
        if !work.describe.isEmpty {
            soundLibrary.save(sounds)
        }
        // Before anything is played: a file on its way takes the place of the sound a show came with.
        let awaited = work.fetch.mapValues(\.name)
        let othersAwaited = awaited != awaitedSounds
        if othersAwaited {
            awaitedSounds = awaited
        }
        if !work.describe.isEmpty || !work.switchOff.isEmpty || !work.switchOn.isEmpty || othersAwaited {
            playbackChanged()
        }
        for (id, sum) in work.delete {
            deleteRecord(of: id, sum: sum)
        }
        for (id, sound) in work.save {
            saveRecord(of: id, sound)
        }
        for (id, sound) in work.fetch {
            fetchRecord(of: id, sound)
        }
        soundRoomChanged()
    }

    /// The merge, once the volume has come to rest.
    private func syncSoundsSoon() {
        guard soundSync != nil else { return }
        soundSyncSoon?.cancel()
        soundSyncSoon = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self?.syncSounds()
        }
    }

    /// A show starts whose sound is not on this device although the person's devices say it has one
    /// (an Apple TV may have emptied its folder): it is asked for now.
    private func askForSound(of showID: String) {
        guard let wanted = soundSync?.sound(for: showID), heldSounds[showID]?.sum != wanted.sum else { return }
        syncSounds()
    }

    private func soundRoomChanged() {
        let noRoom = soundSync?.hasNoRoom ?? false
        let tooLarge = soundSync?.hasTooLarge ?? false
        if noRoom != cloudSoundsHaveNoRoom { cloudSoundsHaveNoRoom = noRoom }
        if tooLarge != cloudSoundsTooLarge { cloudSoundsTooLarge = tooLarge }
    }

    /// Does one piece of work for the sound of a show, unless something is under way for that show
    /// already: what is left to do comes out again at the next merge. `work` says whether it changed
    /// anything, and then the sounds are merged again.
    private func soundWork(for key: String, _ work: @escaping @MainActor () async -> Bool) {
        guard soundTasks[key] == nil else { return }
        soundTasks[key] = Task { [weak self] in
            let changed = await work()
            guard let self else { return }
            self.soundTasks[key] = nil
            if self.deletesAfterwards.remove(key) != nil || changed {
                self.syncSounds()
            }
        }
    }

    /// Waits until nothing is under way for the sounds any more: no merge that waits, nothing being
    /// fetched, sent or deleted. The app never waits for this; tests do.
    func soundsSettled() async {
        while let task = soundSyncSoon ?? soundTasks.values.first ?? offerTasks.values.first {
            await task.value
            if task == soundSyncSoon {
                soundSyncSoon = nil
            }
        }
    }

    private func measure(_ unmeasured: [String: ShowSound]) {
        guard let soundLibrary else { return }
        soundWork(for: "") { [weak self] in
            // Off the main thread: a file of a hundred megabytes takes a moment to read.
            let measured = await Task.detached { unmeasured.compactMapValues { soundLibrary.measured($0) } }.value
            guard let self else { return false }
            for (id, sound) in unmeasured where self.sounds[id]?.file == sound.file {
                if let known = measured[id] {
                    self.sounds[id]?.sum = known.sum
                    self.sounds[id]?.size = known.size
                } else {
                    self.unmeasurable.insert(sound.file)
                }
            }
            soundLibrary.save(self.sounds)
            return true
        }
    }

    /// Fetches the file the person's devices say a show has. It is kept only if it is that very file;
    /// a record that does not match yet is asked for again at the next merge.
    private func fetchRecord(of showID: String, _ wanted: SoundLedger.Sound) {
        guard let soundCloud, let soundLibrary else { return }
        soundWork(for: showID) { [weak self] in
            // The record's sum is asked first, so that a file that is not the one is never downloaded.
            guard (try? await soundCloud.sum(of: showID)) == wanted.sum,
                  let staged = try? await soundCloud.file(of: showID) else { return false }
            let fetched = await Task.detached {
                soundLibrary.adopt(fetched: staged, named: wanted.name, sum: wanted.sum, for: showID)
            }.value
            guard var kept = fetched else { return false }
            // What the devices say may have moved on while the file was on its way.
            guard let self, let now = self.soundSync?.sound(for: showID), now.sum == kept.sum, self.takesSound(showID: showID) else {
                soundLibrary.discard(kept)
                return false
            }
            kept.name = now.name
            kept.volume = now.volume
            let before = self.sounds[showID]
            self.sounds[showID] = kept.clamped
            self.brokenSounds.remove(showID)
            self.awaitedSounds[showID] = nil
            soundLibrary.save(self.sounds)
            // The player moves to the file that arrived; then the copy it replaces can go.
            self.playbackChanged()
            if let before, before.file != kept.file {
                soundLibrary.discard(before)
            }
            return true
        }
    }

    /// Sends a show's file to iCloud. Its entry is written once the record is there. When iCloud has
    /// no room, or does not take the file, the sound stays on this device and Settings says so.
    private func saveRecord(of showID: String, _ wanted: SoundLedger.Sound) {
        guard let soundCloud, let soundLibrary, let sound = sounds[showID], sound.sum == wanted.sum else { return }
        let isPerhapsSent = perhapsSent.remove(showID) != nil
        soundWork(for: showID) { [weak self] in
            do {
                // Switching a sound off left its record where it was: the file need not go again.
                if isPerhapsSent, try await soundCloud.sum(of: showID) == wanted.sum {
                    self?.soundSync?.recordSaved(for: showID, sum: wanted.sum)
                    return true
                }
                try await soundCloud.save(soundLibrary.url(for: sound), sum: wanted.sum, as: showID)
                self?.soundSync?.recordSaved(for: showID, sum: wanted.sum)
                return true
            } catch SoundCloudError.noRoom {
                self?.soundSync?.refuse(showID, sum: wanted.sum, .noRoom)
            } catch SoundCloudError.tooLarge {
                self?.soundSync?.refuse(showID, sum: wanted.sum, .tooLarge)
            } catch {
                // No account, no network: the sound stays on this device and is offered again later.
            }
            self?.soundRoomChanged()
            return false
        }
    }

    /// Deletes the record of a sound that was removed here, unless another device has put another
    /// file there in the meantime.
    private func deleteRecord(of showID: String, sum: String) {
        guard let soundCloud else { return }
        // The show's file may just be on its way here or there: then this comes right after.
        if soundTasks[showID] != nil {
            deletesAfterwards.insert(showID)
        }
        soundWork(for: showID) { [weak self] in
            do {
                if try await soundCloud.sum(of: showID) == sum {
                    try await soundCloud.delete(showID)
                }
            } catch {
                return false
            }
            self?.soundSync?.recordDeleted(for: showID)
            return true
        }
    }

    #if DEBUG
    /// Gives a show a sound as iCloud would have brought it, on a device that cannot be given one by
    /// hand (Apple TV), or takes it away again with nil. For its pictures and for trying its screens;
    /// only in demo mode.
    func soundArrived(from file: URL?, for showID: String) async {
        guard isDemo, let soundLibrary, takesSound(showID: showID) else { return }
        guard let file else {
            dropSound(for: showID, noted: false)
            return
        }
        guard let kept = try? await Task.detached(operation: { try soundLibrary.adopt(file, for: showID) }).value else { return }
        let before = sounds[showID]
        sounds[showID] = kept
        brokenSounds.remove(showID)
        soundLibrary.save(sounds)
        playbackChanged()
        if let before {
            soundLibrary.discard(before)
        }
    }
    #endif

    // MARK: - The sound of a community show (spec/community-sound.md, section 4)

    /// True where the sound a community show comes with can be fetched: where shows can be given sounds
    /// and there is something to ask the website with. Not on an Apple TV.
    var fetchesCommunitySounds: Bool {
        soundFetcher != nil && soundLibrary != nil && soundOutput != nil && changesSounds
    }

    /// What became of the sound a community show came with, for as long as it is not the show's sound.
    enum SoundOfferState: Equatable {
        /// It is being fetched from the website.
        case fetching
        /// It could not be fetched, or was not the file the link named. The person may try again or leave it.
        case failed
    }

    func soundOffer(for showID: String) -> SoundOfferState? {
        guard soundOffers[showID] != nil else { return nil }
        return fetchingSounds.contains(showID) ? .fetching : .failed
    }

    /// Fetches the sound a community show came with and makes it the show's sound, as if the person had
    /// picked the file. Until it is there the offer is remembered on this device, so that the show's
    /// screen can say what became of it.
    func fetchSound(_ sound: CommunitySound, for showID: String) {
        guard fetchesCommunitySounds, takesSound(showID: showID) else { return }
        soundOffers[showID] = sound
        soundLibrary?.saveOffers(soundOffers)
        fetchOfferedSound(for: showID)
    }

    /// Tries again to fetch the sound a show came with.
    func fetchOfferedSound(for showID: String) {
        guard let offer = soundOffers[showID], let soundFetcher, let url = offer.url, offerTasks[showID] == nil else { return }
        fetchingSounds.insert(showID)
        offerTasks[showID] = Task { [weak self] in
            // It stops as soon as more has arrived than the link promised.
            let data = try? await soundFetcher.fetch(url, limit: offer.size)
            guard let self else { return }
            if let data {
                // When it is kept, the offer is over: the show has its sound. Otherwise the offer stays,
                // and the show's screen says that the sound could not be fetched.
                _ = await self.take(data, as: offer, for: showID)
            }
            self.fetchingSounds.remove(showID)
            self.offerTasks[showID] = nil
        }
    }

    /// The person does not want the sound a show came with after all.
    func leaveOfferedSound(for showID: String) {
        offerTasks[showID]?.cancel()
        forgetSoundOffer(for: showID)
    }

    /// Keeps what was fetched only if it is exactly as long as the link said, its SHA-256 is the one
    /// the link named, and this device can play it. Then it is the show's sound like one that was picked.
    private func take(_ data: Data, as offer: CommunitySound, for showID: String) async -> Bool {
        guard data.count == offer.size else { return false }
        let sum = await Task.detached { SoundSum.of(data) }.value
        // The person may have left the offer, or picked a file of their own, while this one was on its way.
        guard sum == offer.sum, soundOffers[showID] == offer else { return false }
        // Under the file's own name, by which it is shown and by which the system knows its kind.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("community-sound-" + UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent(offer.file)
        defer { try? FileManager.default.removeItem(at: folder) }
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              (try? data.write(to: file)) != nil else { return false }
        return await setSound(from: file, for: showID) == .added
    }

    private func forgetSoundOffer(for showID: String) {
        guard soundOffers.removeValue(forKey: showID) != nil else { return }
        soundLibrary?.saveOffers(soundOffers)
    }

    // MARK: - Microphone

    /// Asks the person for the microphone if they were never asked, and remembers a no for the show's screen.
    private func microphoneAllowed() async -> Bool {
        let allowed = await microphone.requestAccess()
        microphoneDenied = !allowed
        return allowed
    }

    /// The microphone is on only while a show that follows sound plays in some place and is not paused
    /// (on iOS: while the app is in front). It is taken and released here, after everything that starts,
    /// stops, pauses or resumes a show. Several places follow the same microphone.
    private func updateMicrophone() {
        let listens = runs.values.contains { run in
            guard let engine = run.engine else { return false }
            return run.config.pattern == .sound && !engine.isPaused
        }
        if listens {
            microphone.start()
        } else {
            microphone.stop()
        }
    }

    #if DEBUG
    /// The first screen as it is before a bridge is paired, for its pictures and to try it with a keyboard.
    /// The app stays in demo mode, in which that screen asks nothing on the network.
    func showConnectForPictures() {
        guard isDemo else { return }
        stopAll()
        enter(.onboarding)
    }

    /// Connects to a bridge that answers through the model's `transport`, as the app is after pairing but
    /// without the keychain. For tests, which hand the model a stand-in for the network. The first bridge
    /// also stands for the one of a version that knew no other, so that its places answer to their ids
    /// alone.
    func adopt(_ paired: PairedBridge, key: String = "test-key") async {
        if isDemo || phase != .ready {
            stopAll()
            isDemo = false
        }
        findBridge = { _ in nil }
        if links.isEmpty, storage.formerBridgeID == nil {
            storage.formerBridgeID = paired.id
        }
        let link = pair(paired, key: key)
        if phase != .ready {
            enter(.ready)
        }
        resumeHandOvers()
        await ask(link).value
    }

    /// The targets of the commands that wait to be sent, in line, bridge by bridge. For tests.
    var waitingCommandKeys: [String] { links.flatMap { $0.queue?.pendingKeys ?? [] } }
    #endif
}

/// Something that is waited for and has happened, or not yet.
@MainActor
private final class Flag {
    var isSet = false
}

/// The running part of one playing place.
private struct Run {
    /// The show as it went into the place's scene: with which settings, and into which scene for each
    /// room or zone (a place that is all the lights of a bridge uses those of its rooms).
    struct Written {
        var tuning: ShowTuning
        var scenes: [String: SceneKeeper.Placed]
    }

    let config: ShowConfig
    /// Which start made it. A start that waited for the bridge goes on only if it is still the one.
    let token: Int
    /// What tells this show from any other that is put into the place's scene (spec/on-the-bridge.md,
    /// section 2).
    var mark: String
    /// Nil for the moment between Play and the first frame, while the lights' state is read, and for a
    /// place the bridge carried on while the app was not running.
    var engine: ShowEngine?
    var output: HueShowOutput?
    /// The person paused this place's show from the system's controls. It waits until they carry on.
    var isPausedByPerson = false
    /// How putting a show into its scene went.
    enum Placing {
        case done
        /// The bridge answered and would not have it.
        case refused
        /// The bridge did not answer.
        case unanswered
    }

    /// Puts the show into the place's scene.
    var sceneTask: Task<Placing, Never>?
    var written: Written?
    /// The show is in its scene, or has turned out not to go into one: the app looks from then on whether
    /// another device starts a show on these lights (spec/on-the-bridge.md, section 9).
    var isPlaced = false
    /// The marks the first of those looks found, by the scene's id.
    var remembered: [String: String]?
    /// The place waited and is about to carry on, once the app has looked.
    var awaitsLook = false
    /// The bridge is being asked to carry this show on, at this moment.
    var isHandingOver = false
    /// The bridge carries this show on by itself. The app sends nothing to these lights.
    var isCarried = false
    /// The bridge did not take the show, or nothing is handed over at all: it pauses, as it did
    /// before shows went on without the app. Not tried again until the app can play.
    var staysBehind = false
    /// Demo mode: the show played when the app was left, and plays again, from its beginning, when
    /// the app is back.
    var wasLeft = false
}

/// One place that plays, as the screens see it.
@MainActor
struct PlaySession: Identifiable {
    /// The room, the zone or the whole home, with the lights the show drives there.
    let place: HueGroup
    let show: ShowConfig
    /// Nil for the moment between Play and the first frame, while the lights' state is read, and for a
    /// place the bridge carried on while the app was not running.
    let engine: ShowEngine?
    let startedAt: Date
    /// The Hue Bridge carries the show on by itself, because the app cannot play
    /// (spec/on-the-bridge.md). The show plays, without its steps: its colours drift at its pace.
    var isOnBridge = false
    /// The bridge is being asked to carry the show on, at this moment.
    var isLeaving = false

    nonisolated var id: String { place.id }

    /// Nothing is being sent to the lights of this place until the show carries on. A place the
    /// bridge has is never paused.
    var isPaused: Bool { !isOnBridge && !isLeaving && (engine?.isPaused ?? false) }

    /// The short state of the place, wherever one is shown: "Paused", "On the bridge" or "Playing".
    var stateWord: String {
        isPaused ? L10n.commonPaused : isOnBridge ? L10n.commonOnTheBridge : L10n.commonPlaying
    }
}

/// The three places of demo mode, which share no dot, so that several shows at once can be tried without a
/// bridge (spec/rooms.md, section 5).
enum DemoPlace: String, CaseIterable, Sendable {
    case room, kitchen, bedroom

    /// The place's id among the model's groups. The first keeps the id demo mode's one room always had.
    var groupID: String {
        self == .room ? "demo" : "demo-" + rawValue
    }

    var dotCount: Int {
        switch self {
        case .room: 6
        case .kitchen: 4
        case .bedroom: 3
        }
    }

    var name: String {
        switch self {
        case .room: L10n.demoRoom
        case .kitchen: L10n.demoKitchen
        case .bedroom: L10n.demoBedroom
        }
    }

    /// Reads what a start argument says plays where: `kitchen=campfire,bedroom=ocean`, in the order the
    /// shows are to be started. A part that names no demo place, or no show, is passed over.
    static func plays(from text: String) -> [(place: DemoPlace, showID: String)] {
        text.split(separator: ",").compactMap { part in
            let sides = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard sides.count == 2, let place = DemoPlace(rawValue: sides[0].lowercased()), !sides[1].isEmpty else { return nil }
            return (place, sides[1])
        }
    }
}

/// What the sheet that adds a show from a link starts with.
enum LinkEntry: Identifiable, Equatable {
    /// "Add from a link" on the home screen: nothing yet, the person pastes a link.
    case paste
    /// A link that came in from outside the app held this show, and named this sound beside it if it
    /// is a community show that comes with one.
    case offer(CustomShow, sound: CommunitySound? = nil)

    var id: String {
        switch self {
        case .paste: "paste"
        case .offer(let show, let sound): "offer " + ShowLink.json(for: show) + (sound?.sum ?? "")
        }
    }
}
