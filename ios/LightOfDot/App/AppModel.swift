import Foundation
import Observation

/// The app's state: which bridge it talks to, what it found there, and which show is playing.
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
        /// The request named a place the bridge does not have. Nothing is started anywhere else.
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
    private(set) var bridge: PairedBridge?
    private(set) var lights: [HueLight] = []
    private(set) var groups: [HueGroup] = []
    private(set) var selectedGroupID: String?
    private(set) var isRefreshing = false
    private(set) var connectionError: String?
    /// The bridge refused the stored key or showed a different certificate; only pairing again helps.
    private(set) var needsPairing = false
    /// Which places play which shows, and how their lights looked before (spec/rooms.md).
    private(set) var board = PlaceBoard()
    /// The running part of each playing place, by the place's id.
    private var runs: [String: Run] = [:]
    private(set) var tunings: [String: ShowTuning]
    /// What each show keeps about its sound, by the show's id (spec/show-sound.md).
    private(set) var sounds: [String: ShowSound] = [:]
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
    @ObservationIgnored private var api: HueAPI?
    @ObservationIgnored private var queue: CommandQueue?
    @ObservationIgnored private var consecutiveFailures = 0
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
    /// The merge that waits for the volume to come to rest.
    @ObservationIgnored private var soundSyncSoon: Task<Void, Never>?
    /// Copies whose sum could not be worked out, by file name. They are not tried again in this run.
    @ObservationIgnored private var unmeasurable: Set<String> = []
    /// Asks the website for the sound of a community show. The app puts its fetcher here when it starts;
    /// nil where nothing is fetched (Apple TV), and then a link's sound is passed over.
    @ObservationIgnored var soundFetcher: (any SoundFetcher)?
    /// The fetches from the website that are under way, by the show's id.
    @ObservationIgnored private var offerTasks: [String: Task<Void, Never>] = [:]
    /// True where the system stops the app's sound when the app leaves the screen (Apple TV): there a
    /// sound pauses with its show and carries on with it, and never keeps a show running off screen.
    @ObservationIgnored var soundPausesOffScreen = false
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
        customShows = storage.customShows
        restoreOnStop = storage.restoreOnStop
        keepAwake = storage.keepAwake
        appearance = storage.appearance
        selectedGroupID = storage.selectedGroupID
        keepsShowsInCloud = storage.showsInCloud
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

    var selectedGroup: HueGroup? {
        groups.first { $0.id == selectedGroupID } ?? groups.first { $0.kind == .room } ?? groups.first
    }

    /// The lights the next show will drive, in dot order: those of the current place.
    var targetLights: [HueLight] {
        selectedGroup.map(lights(in:)) ?? []
    }

    /// The lights of a place that a show can drive, in dot order.
    func lights(in group: HueGroup) -> [HueLight] {
        let byID = Dictionary(lights.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return group.lightIDs.compactMap { byID[$0] }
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
        board.playing.compactMap { entry in
            guard let run = runs[entry.place.id] else { return nil }
            return PlaySession(place: entry.place, show: run.config, engine: run.engine, startedAt: entry.startedAt)
        }
    }

    var isPlaying: Bool { !board.isEmpty }

    /// What plays in one place; nil when nothing does.
    func session(in placeID: String?) -> PlaySession? {
        guard let placeID else { return nil }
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

    /// Whether the bridge has a place with this id. A place that is gone from the bridge still counts for
    /// as long as its show plays, so that it can be stopped.
    func knows(placeID: String) -> Bool {
        groups.contains { $0.id == placeID } || board.playing(in: placeID) != nil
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

    /// Loads what the app remembered and connects to the bridge. The screens and Siri may both ask for it;
    /// they wait for the same piece of work.
    func bootstrap() async {
        if bootstrapTask == nil {
            bootstrapTask = Task { await self.loadRemembered() }
        }
        await bootstrapTask?.value
    }

    private func loadRemembered() async {
        guard phase == .launching else { return }
        if let saved = storage.bridge, let key = KeychainStore.get(account: saved.id) {
            connect(to: saved, key: key)
            enter(.ready)
            await refresh()
        } else if storage.isDemo {
            enterDemo()
        } else {
            enter(.onboarding)
        }
    }

    /// Called once the bridge has handed out a key.
    func completePairing(with found: DiscoveredBridge, appKey: String, fingerprint: String) async {
        stopAll()
        let paired = PairedBridge(id: found.id, host: found.host, name: found.name, fingerprint: fingerprint)
        if let previous = bridge, previous.id != paired.id {
            KeychainStore.delete(account: previous.id)
        }
        KeychainStore.set(appKey, account: paired.id)
        storage.bridge = paired
        storage.isDemo = false
        isDemo = false
        lights = []
        groups = []
        connect(to: paired, key: appKey)
        enter(.ready)
        await refresh()
    }

    func enterDemo() {
        stopAll()
        isDemo = true
        storage.isDemo = true
        connectionError = nil
        needsPairing = false
        // Three places that share no dot, so that several shows at once can be tried without a bridge.
        var dots: [HueLight] = []
        var places: [HueGroup] = []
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
            places.append(HueGroup(id: place.groupID, name: place.name, kind: .room, lightIDs: own.map(\.id), groupedLightID: nil))
        }
        lights = dots
        groups = places
        enter(.ready)
    }

    func leaveDemo() {
        stopAll()
        isDemo = false
        storage.isDemo = false
        lights = []
        groups = []
        enter(.onboarding)
    }

    /// Goes back to the connect screen to pair again, keeping the remembered bridge until that succeeds.
    func beginPairingAgain() {
        stopAll()
        enter(.onboarding)
    }

    /// Returns to the home screen without pairing, when a remembered bridge is still there.
    func cancelPairingAgain() {
        guard bridge != nil, !isDemo else { return }
        enter(.ready)
    }

    /// Changes what the app shows as a whole; whatever was open on top of the old screen is closed.
    private func enter(_ next: Phase) {
        phase = next
        path = []
    }

    func disconnectBridge() {
        stopAll()
        if let bridge {
            KeychainStore.delete(account: bridge.id)
        }
        storage.bridge = nil
        bridge = nil
        api = nil
        queue = nil
        lights = []
        groups = []
        connectionError = nil
        needsPairing = false
        enter(.onboarding)
    }

    func refresh() async {
        guard !isDemo, api != nil, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            try await load()
        } catch HueError.unauthorized {
            fail(HueError.unauthorized.localizedDescription, needsPairing: true)
        } catch HueError.identityChanged {
            fail(HueError.identityChanged.localizedDescription, needsPairing: true)
        } catch {
            // The router may have given the bridge a new address. Look for it by id and try once more.
            if await relocateBridge(), (try? await load()) != nil {
                return
            }
            fail(L10n.hueErrorUnreachable, needsPairing: false)
        }
    }

    private func load() async throws {
        guard let api else { return }
        let loadedLights = try await api.lights()
        let loadedGroups = try await api.groups(for: loadedLights)
        lights = loadedLights
        groups = loadedGroups
        connectionError = nil
        needsPairing = false
        consecutiveFailures = 0
    }

    private func fail(_ message: String, needsPairing: Bool) {
        connectionError = message
        self.needsPairing = needsPairing
    }

    private func connect(to paired: PairedBridge, key: String) {
        bridge = paired
        let api = HueAPI(http: transport(paired), appKey: key)
        self.api = api
        let queue = CommandQueue { command in
            try await api.send(command)
        }
        queue.onSuccess = { [weak self] in
            self?.consecutiveFailures = 0
        }
        queue.onFailure = { [weak self] command, error in
            self?.commandFailed(command, error)
        }
        self.queue = queue
    }

    private func relocateBridge() async -> Bool {
        guard let bridge, let key = KeychainStore.get(account: bridge.id) else { return false }
        guard let host = await HueDiscovery().locate(bridgeID: bridge.id), host != bridge.host else { return false }
        var moved = bridge
        moved.host = host
        storage.bridge = moved
        connect(to: moved, key: key)
        return true
    }

    // MARK: - Target and settings

    /// Makes a place the current one: the place the screens act on. Nothing stops because of it.
    func select(groupID: String) {
        guard groupID != selectedGroup?.id else { return }
        selectedGroupID = groupID
        storage.selectedGroupID = groupID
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
    /// it stop first (spec/rooms.md, section 1). A place the bridge does not have starts nothing.
    ///
    /// `announce` is false when Siri or a shortcut asked for the show; the system already knows about those.
    func start(_ config: ShowConfig, in placeID: String? = nil, announce: Bool = true) async {
        let wanted = placeID ?? selectedGroup?.id
        guard let place = groups.first(where: { $0.id == wanted }) else { return }
        let targets = lights(in: place)
        guard !targets.isEmpty else { return }
        // The microphone is asked for here, when Play is pressed. A no leaves whatever plays as it was.
        if config.pattern == .sound, !(await microphoneAllowed()) { return }
        startToken += 1
        let token = startToken

        // The place as the show drives it: the lights the app knows, in dot order.
        var driven = place
        driven.lightIDs = targets.map(\.id)
        let plan = board.start(showID: config.id, in: driven, at: Date())
        for gone in plan.stopped + [plan.replaced].compactMap({ $0 }) {
            runs[gone.place.id]?.engine?.stop()
            runs[gone.place.id] = nil
            queue?.drop(gone.place.commandKeys)
        }
        // Only what waits for this place's lights is dropped; the other places keep their turn.
        queue?.drop(driven.commandKeys)
        runs[place.id] = Run(config: config, token: token)
        putBack(plan.putBack)
        consecutiveFailures = 0
        playbackChanged()
        // A sound that is gone from this device is asked for again; the show does not wait for it.
        askForSound(of: config.id)

        var showOutput: HueShowOutput?
        if !isDemo, let api, let queue {
            if !plan.unrecorded.isEmpty {
                // Replacing a show keeps the record, so the lights are not flashed back in between; so
                // does taking lights over from another place. Only what no show drove yet is read.
                let fresh = try? await api.lights()
                guard runs[place.id]?.token == token else { return }
                let unrecorded = Set(plan.unrecorded)
                board.record((fresh ?? targets).filter { unrecorded.contains($0.id) })
            }
            showOutput = HueShowOutput(lights: targets, groupedLightID: place.groupedLightID, queue: queue)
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
        runs[place.id]?.engine = engine
        runs[place.id]?.output = showOutput
        engine.start()
        playbackChanged()
        if announce {
            onShowStarted?(config)
        }
    }

    // MARK: - Requests from outside the app's screens (Siri, Shortcuts, Spotlight, the watch)

    /// Plays a show and brings its screen up. Waits for the app to be connected first, because the
    /// request may be what launched it. It plays in the current place unless the request names one, which
    /// then becomes the current place; a place the bridge does not have is refused and never replaced by
    /// another (spec/rooms.md, section 4).
    func play(showID: String, placeID: String? = nil) async -> PlayOutcome {
        await bootstrap()
        guard phase == .ready, !needsPairing else { return .notConnected }
        guard let config = show(id: showID) else { return .unknownShow }
        // The bridge may have a room since the app last looked.
        if targetLights.isEmpty || (placeID != nil && !groups.contains { $0.id == placeID }) {
            await refresh()
        }
        if let placeID {
            guard groups.contains(where: { $0.id == placeID }) else {
                return connectionError == nil ? .unknownPlace : .unreachable
            }
            select(groupID: placeID)
        }
        guard let place = selectedGroup, !targetLights.isEmpty else {
            return connectionError == nil ? .noLights : .unreachable
        }
        path = [.show(config.id)]
        await start(config, in: place.id, announce: false)
        if config.pattern == .sound, microphoneDenied { return .microphoneDenied }
        return .started(show: config.name, place: isDemo ? nil : place.name, lights: targetLights.count)
    }

    /// Opens a show's screen without starting it. False when there is no such show or the app is not set up.
    /// A place that is named and that the bridge has becomes the current one; nothing stops or starts.
    func reveal(showID: String, placeID: String? = nil) async -> Bool {
        await bootstrap()
        guard phase == .ready, show(id: showID) != nil else { return false }
        if let placeID, groups.contains(where: { $0.id == placeID }) {
            select(groupID: placeID)
        }
        path = [.show(showID)]
        return true
    }

    /// Stops the show of one place, or with nil every show, and waits until the lights have been put
    /// back, for a caller the system may suspend as soon as it has its answer. Returns the names of the
    /// shows that were stopped, in the order they were started; empty if none played there.
    @discardableResult
    func stopAndSettle(placeID: String? = nil) async -> [String] {
        let stopped = sessions.filter { placeID == nil || $0.place.id == placeID }.map(\.show.name)
        guard !stopped.isEmpty else { return [] }
        if let placeID {
            stop(placeID: placeID)
        } else {
            stopAll()
        }
        await queue?.settle(within: 5)
        return stopped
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
        guard let stopped = board.stop(placeID: placeID) else { return }
        finish(stopped)
        playbackChanged()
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
        let id = stopped.playing.place.id
        runs[id]?.engine?.stop()
        runs[id] = nil
        queue?.drop(stopped.playing.place.commandKeys)
        putBack(stopped.putBack)
    }

    /// Queues the commands that put lights back the way they were recorded, unless that is switched off.
    private func putBack(_ recorded: [HueLight]) {
        guard restoreOnStop, let queue else { return }
        for command in Self.restoreCommands(for: recorded) {
            queue.submit(command)
        }
    }

    /// On iOS the app can only send commands while it is in front, so a show pauses in the background.
    /// On a Mac a show carries on, and this is never told that the app left the front.
    ///
    /// While the sound of a show plays, iOS keeps the app running off screen, and then the shows carry
    /// on as well (spec/show-sound.md, section 3). A show that was paused from the system's controls
    /// carries on when the app is opened again.
    func setForeground(_ isForeground: Bool) {
        if isForeground, !isInFront {
            for id in runs.keys {
                runs[id]?.isPausedByPerson = false
            }
        }
        isInFront = isForeground
        playbackChanged()
    }

    /// Holds the show of one place, and its sound if it is the one that plays, until `carryOn`. The other
    /// places play on. This is what Pause in the system's controls does.
    func pause(placeID: String) {
        guard runs[placeID] != nil, runs[placeID]?.isPausedByPerson == false else { return }
        runs[placeID]?.isPausedByPerson = true
        playbackChanged()
    }

    /// Lets a show that was paused with `pause` carry on from where it was.
    func carryOn(placeID: String) {
        guard runs[placeID]?.isPausedByPerson == true else { return }
        runs[placeID]?.isPausedByPerson = false
        playbackChanged()
    }

    /// Whether the show of a place is held: nothing is sent to its lights until it carries on. Off
    /// screen every show is held unless a sound keeps the app running; the show that listens is held
    /// there in any case, because it listens only while the app is on screen.
    private func isHeld(_ run: Run, soundCarries: Bool) -> Bool {
        if run.isPausedByPerson { return true }
        if isInFront { return false }
        return !soundCarries || run.config.pattern == .sound
    }

    /// Call after anything that starts, stops, pauses or carries on a show. Brings everything that
    /// depends on what plays up to date: each show's pace, the screen that stays awake, the microphone,
    /// and what the system is told.
    private func playbackChanged() {
        updateSound()
        // The bridge's budget is shared: each show paces itself by all the lights that are driven.
        let driven = board.lightCount
        let soundCarries = soundCarries
        for run in runs.values {
            guard let engine = run.engine else { continue }
            engine.drivenLights = driven
            if isHeld(run, soundCarries: soundCarries) {
                engine.pause()
            } else {
                engine.resume()
            }
        }
        updateIdleTimer()
        updateMicrophone()
        let playback = playback
        if playback != reportedPlayback {
            reportedPlayback = playback
            onPlaybackChanged?(playback)
        }
    }

    /// Commands that put lights back the way a snapshot recorded them.
    nonisolated static func restoreCommands(for snapshot: [HueLight]) -> [HueCommand] {
        snapshot.map { light in
            guard light.isOn else {
                // No explicit transition: some lamps that are faded off with one come back at their lowest level.
                return HueCommand(resource: .light, id: light.id, update: LightUpdate(on: false))
            }
            var update = LightUpdate(on: true, brightness: min(max(light.brightness, 1), 100), durationMs: 400)
            if light.supportsColorTemperature, let mirek = light.mirek {
                update.mirek = mirek
            } else if light.supportsColor, let xy = light.xy {
                update.xy = xy
            }
            return HueCommand(resource: .light, id: light.id, update: update)
        }
    }

    private func commandFailed(_ command: HueCommand, _ error: Error) {
        for run in runs.values {
            run.output?.forget(command)
        }
        let hueError = error as? HueError
        if hueError == .unauthorized || hueError == .identityChanged {
            abandonShows()
            fail((hueError ?? .unauthorized).localizedDescription, needsPairing: true)
            return
        }
        consecutiveFailures += 1
        // The bridge cannot be reached: every show stops, whichever place the commands were for.
        if consecutiveFailures >= Self.failureLimit, isPlaying {
            abandonShows()
            fail(L10n.errorBridgeLost, needsPairing: false)
        }
    }

    /// Ends every show without trying to restore the lights, because the bridge is not listening.
    private func abandonShows() {
        startToken += 1
        for run in runs.values {
            run.engine?.stop()
        }
        runs = [:]
        board.abandon()
        queue?.clear()
        consecutiveFailures = 0
        playbackChanged()
    }

    private func updateIdleTimer() {
        Platform.showIsPlaying(isPlaying, keepAwake: keepAwake)
    }

    // MARK: - The sound of a show (spec/show-sound.md)

    /// What a show keeps about its sound; nil when it has none. The show that listens never has one: it
    /// would hear itself.
    func sound(for showID: String) -> ShowSound? {
        guard show(id: showID)?.pattern != .sound else { return nil }
        return sounds[showID]
    }

    /// True where a show can be given a sound: not on an Apple TV, which has the sounds that iCloud
    /// brings, and never the show that listens.
    func canHaveSound(_ config: ShowConfig) -> Bool {
        soundLibrary != nil && soundOutput != nil && changesSounds && config.pattern != .sound
    }

    /// The show has a sound that cannot be played any more: the copy is gone or damaged. The show plays
    /// silently, and its screen says so.
    func soundIsMissing(for showID: String) -> Bool {
        guard let sound = sound(for: showID), let soundLibrary else { return false }
        return brokenSounds.contains(showID) || !soundLibrary.holds(sound)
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
        if let before = sounds[showID] {
            kept.volume = before.volume
            sounds[showID] = kept
            soundLibrary.discard(before)
        } else {
            sounds[showID] = kept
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

    /// Takes a show's sound away and deletes the copy.
    func removeSound(for showID: String) {
        guard changesSounds else { return }
        dropSound(for: showID, noted: true)
        syncSounds()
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

    /// From 0 to 1; acts at once on a sound that plays.
    func setSoundVolume(_ volume: Double, for showID: String) {
        guard changesSounds, var sound = sounds[showID] else { return }
        sound.volume = volume
        sound = sound.clamped
        guard sound != sounds[showID] else { return }
        sounds[showID] = sound
        soundLibrary?.save(sounds)
        playbackChanged()
        if let shared = sound.shared {
            soundSync?.noteSet(shared, for: showID)
        }
        // A slider tells of every step on its way; the other devices hear of where it came to rest.
        syncSoundsSoon()
    }

    /// The sound a show plays with: the one it keeps, if its copy is there and plays.
    private func playableSound(for config: ShowConfig) -> ShowSound? {
        guard let soundLibrary, config.pattern != .sound, !brokenSounds.contains(config.id),
              let sound = sounds[config.id], soundLibrary.holds(sound)
        else { return nil }
        return sound
    }

    /// True while a sound is heard, which on iOS keeps the app running off screen. A sound turned down to
    /// nothing is not played at all, so that silence never keeps the app running.
    private var soundCarries: Bool {
        guard let cue = director.cue, !cue.isPaused, cue.volume > 0 else { return false }
        return soundOutput?.isSounding ?? false
    }

    /// Brings the player up to date with what plays: one sound at a time, that of the show started last
    /// among those that have one.
    private func updateSound() {
        guard let soundOutput, let soundLibrary else { return }
        let candidates = sessions.map { session in
            SoundDirector.Candidate(
                placeID: session.place.id,
                place: session.place.name,
                showID: session.show.id,
                showName: session.show.name,
                startedAt: session.startedAt,
                // Where the system stops the sound off screen, it waits there with its show.
                isPaused: (runs[session.place.id]?.isPausedByPerson ?? false) || (soundPausesOffScreen && !isInFront),
                sound: playableSound(for: session.show)
            )
        }
        for step in director.follow(candidates) {
            switch step {
            case .play(let cue):
                soundOutput.play(soundLibrary.directory.appendingPathComponent(cue.file), volume: cue.volume, title: cue.title, place: cue.place)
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
        let work = soundSync.merge(held: heldSounds, knows: { takesSound(showID: $0) })
        for id in work.remove {
            dropSound(for: id, noted: false)
        }
        for (id, described) in work.describe {
            guard var sound = sounds[id] else { continue }
            sound.name = described.name
            sound.volume = described.volume
            sounds[id] = sound.clamped
        }
        if !work.describe.isEmpty {
            soundLibrary.save(sounds)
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
        let awaited = work.fetch.mapValues(\.name)
        if awaited != awaitedSounds {
            awaitedSounds = awaited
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
            if changed {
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
        soundWork(for: showID) { [weak self] in
            do {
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
    /// Connects to a bridge that answers through the model's `transport`, as the app is after pairing but
    /// without the keychain. For tests, which hand the model a stand-in for the network.
    func adopt(_ paired: PairedBridge, key: String = "test-key") async {
        stopAll()
        isDemo = false
        connect(to: paired, key: key)
        enter(.ready)
        await refresh()
    }

    /// The targets of the commands that wait to be sent, in line. For tests.
    var waitingCommandKeys: [String] { queue?.pendingKeys ?? [] }
    #endif
}

/// The running part of one playing place.
private struct Run {
    let config: ShowConfig
    /// Which start made it. A start that waited for the bridge goes on only if it is still the one.
    let token: Int
    /// Nil for the moment between Play and the first frame, while the lights' state is read.
    var engine: ShowEngine?
    var output: HueShowOutput?
    /// The person paused this place's show from the system's controls. It waits until they carry on.
    var isPausedByPerson = false
}

/// One place that plays, as the screens see it.
@MainActor
struct PlaySession: Identifiable {
    /// The room, the zone or the whole home, with the lights the show drives there.
    let place: HueGroup
    let show: ShowConfig
    /// Nil for the moment between Play and the first frame, while the lights' state is read.
    let engine: ShowEngine?
    let startedAt: Date

    nonisolated var id: String { place.id }

    /// Nothing is being sent to the lights of this place until the show carries on.
    var isPaused: Bool { engine?.isPaused ?? false }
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
