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
        /// The show follows sound and the person has not allowed the microphone.
        case microphoneDenied
    }

    static let demoDotCount = 6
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
    private(set) var activeShowID: String?
    private(set) var engine: ShowEngine?
    private(set) var tunings: [String: ShowTuning]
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
    /// The sheet that adds a show from a link, while it is up.
    var linkEntry: LinkEntry?
    /// A short message about a link that came in, shown once.
    var linkNotice: String?

    @ObservationIgnored private let storage: Storage
    @ObservationIgnored private var api: HueAPI?
    @ObservationIgnored private var queue: CommandQueue?
    @ObservationIgnored private var output: HueShowOutput?
    /// How the target lights looked before the first show of a session started.
    @ObservationIgnored private var snapshot: [HueLight]?
    @ObservationIgnored private var consecutiveFailures = 0
    @ObservationIgnored private var startToken = 0
    @ObservationIgnored private var bootstrapTask: Task<Void, Never>?
    /// What the show that follows sound listens with. Tests put a stand-in here.
    @ObservationIgnored var microphone: SoundInput = SoundListener()
    /// Called when the shows the user made have changed, so Siri and Spotlight can be told.
    @ObservationIgnored var onShowsChanged: (() -> Void)?
    /// Called when a show was started from the app's own screens.
    @ObservationIgnored var onShowStarted: ((ShowConfig) -> Void)?
    /// Called when a show starts, pauses, carries on or ends, with what is playing then (nil: nothing).
    /// The Live Activity is kept up to date from here.
    @ObservationIgnored var onPlaybackChanged: ((PlaybackStatus?) -> Void)?
    @ObservationIgnored private var playingSince: Date?
    /// Keeps the shows the same on the person's other devices. Nil where there is no store for that (tests).
    @ObservationIgnored private let sync: ShowSync?
    @ObservationIgnored private let cloudAccount: () -> Bool
    /// A message that waits for the sheet to close, because two things cannot come up at once.
    @ObservationIgnored private var noticeAfterSheet: String?
    /// True once `showForPictures` has put a show on the screens that must not leave this run of the app.
    @ObservationIgnored private var holdsPictureShow = false

    /// `cloud` is where the shows are kept between the person's devices; with nil they stay on this one.
    /// With `cloudWrites` false this device takes in what the others made and never writes (Apple TV).
    init(
        storage: Storage = Storage(),
        cloud: CloudStore? = nil,
        cloudWrites: Bool = true,
        cloudAccount: @escaping () -> Bool = { ICloudShowStore.isAccountAvailable },
        now: @escaping () -> Date = Date.init
    ) {
        self.storage = storage
        self.cloudAccount = cloudAccount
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

    /// The lights the next show will drive, in dot order.
    var targetLights: [HueLight] {
        guard let group = selectedGroup else { return [] }
        let byID = Dictionary(lights.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return group.lightIDs.compactMap { byID[$0] }
    }

    var activeShow: ShowConfig? {
        activeShowID.flatMap(show(id:))
    }

    /// What is playing now, as it is told to the Lock Screen and the Dynamic Island; nil when nothing plays.
    var playback: PlaybackStatus? {
        guard let config = activeShow, let engine else { return nil }
        return PlaybackStatus(
            showID: config.id,
            showName: config.name,
            colors: Array(config.palette.prefix(PlaybackStatus.maxColors)),
            place: isDemo ? nil : selectedGroup?.name,
            lightCount: engine.count,
            isPaused: engine.isPaused,
            startedAt: playingSince ?? Date()
        )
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
        stopShow()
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
        stopShow()
        isDemo = true
        storage.isDemo = true
        connectionError = nil
        needsPairing = false
        lights = (1...Self.demoDotCount).map {
            HueLight(
                id: "demo-\($0)",
                name: L10n.demoDotName($0),
                deviceID: "demo-device-\($0)",
                supportsDimming: true,
                supportsColor: true,
                supportsColorTemperature: true
            )
        }
        groups = [HueGroup(id: "demo", name: L10n.demoRoom, kind: .room, lightIDs: lights.map(\.id), groupedLightID: nil)]
        enter(.ready)
    }

    func leaveDemo() {
        stopShow()
        isDemo = false
        storage.isDemo = false
        lights = []
        groups = []
        enter(.onboarding)
    }

    /// Goes back to the connect screen to pair again, keeping the remembered bridge until that succeeds.
    func beginPairingAgain() {
        stopShow()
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
        stopShow()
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
        let api = HueAPI(http: HueTransport(host: paired.host, pinnedFingerprint: paired.fingerprint), appKey: key)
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

    func select(groupID: String) {
        guard groupID != selectedGroup?.id else { return }
        stopShow()
        selectedGroupID = groupID
        storage.selectedGroupID = groupID
    }

    func setTuning(_ tuning: ShowTuning, for showID: String) {
        let clamped = tuning.clamped
        tunings[showID] = clamped
        storage.tunings = tunings
        if activeShowID == showID {
            engine?.speed = clamped.speed
            engine?.brightness = clamped.brightness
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
        if activeShowID == clean.id {
            stopShow()
        }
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
        if activeShowID == id {
            stopShow()
        }
        customShows.removeAll { $0.id == id }
        storage.customShows = customShows
        if tunings.removeValue(forKey: id) != nil {
            storage.tunings = tunings
        }
        onShowsChanged?()
        syncShows()
    }

    // MARK: - The same shows on the person's other devices

    /// Takes in what the person's other devices did to the shows, and hands on what was done here. Called at
    /// launch, when the app comes to the front, when iCloud says something changed, and after a save or delete.
    func syncShows() {
        guard let sync, !holdsPictureShow else { return }
        let merged = sync.merge(customShows)
        if cloudIsFull != sync.isFull {
            cloudIsFull = sync.isFull
        }
        guard merged != customShows else { return }
        // A show that was changed or deleted elsewhere while it plays here stops, as it does when it is edited here.
        if let playing = activeShowID, let before = customShow(id: playing), merged.first(where: { $0.id == playing }) != before {
            stopShow()
        }
        customShows = merged
        storage.customShows = merged
        let ids = Set(merged.map(\.id))
        let orphaned = tunings.keys.filter { $0.hasPrefix(CustomShow.idPrefix) && !ids.contains($0) }
        if !orphaned.isEmpty {
            orphaned.forEach { tunings.removeValue(forKey: $0) }
            storage.tunings = tunings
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
        syncShows()
    }

    // MARK: - Shows that arrive in a link

    /// What a link holds, set against the shows that are here.
    enum LinkContent: Equatable {
        /// A show this device does not have yet, ready to be added. It has no id until it is.
        case offer(CustomShow)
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
        return .offer(show)
    }

    /// A link came in from outside the app. The person is asked whether to add its show; nothing plays and
    /// nothing is stored until they say so.
    func receive(link text: String) async {
        await bootstrap()
        switch read(link: text) {
        case .offer(let show):
            linkEntry = .offer(show)
        case .already(let id):
            openExisting(showID: id)
        case .unreadable:
            tell(L10n.importInvalid)
        }
    }

    /// Adds a show that came in a link as a new show of this device, and opens its screen. It does not play.
    /// Before a bridge or demo mode is chosen there is no screen to open it on, and nothing on the Connect
    /// screen would tell that the show was kept; then a message says so.
    @discardableResult
    func add(shared show: CustomShow) -> CustomShow {
        var copy = show
        copy.id = Self.newShowID()
        let saved = save(copy)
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

    /// `announce` is false when Siri or a shortcut asked for the show; the system already knows about those.
    func start(_ config: ShowConfig, announce: Bool = true) async {
        let targets = targetLights
        guard !targets.isEmpty else { return }
        // The microphone is asked for here, when Play is pressed. A no leaves whatever plays as it was.
        if config.pattern == .sound, !(await microphoneAllowed()) { return }
        startToken += 1
        let token = startToken

        // Switching from one show to another keeps the original snapshot, so the lights are
        // not flashed back to their old state in between.
        engine?.stop()
        engine = nil
        output = nil
        queue?.clear()
        activeShowID = config.id
        consecutiveFailures = 0
        updateIdleTimer()
        updateMicrophone()

        var showOutput: HueShowOutput?
        if !isDemo, let api, let queue {
            if snapshot == nil {
                let ids = Set(targets.map(\.id))
                let fresh = try? await api.lights()
                guard token == startToken else { return }
                snapshot = (fresh ?? targets).filter { ids.contains($0.id) }
            }
            showOutput = HueShowOutput(lights: targets, groupedLightID: selectedGroup?.groupedLightID, queue: queue)
        }

        let engine = ShowEngine(
            config: config,
            count: targets.count,
            groupAvailable: isDemo || selectedGroup?.groupedLightID != nil,
            tuning: tuning(for: config.id)
        )
        engine.output = showOutput
        if config.pattern == .sound {
            engine.soundSource = { [microphone] in microphone.reading() }
        }
        output = showOutput
        self.engine = engine
        engine.start()
        updateMicrophone()
        playingSince = Date()
        onPlaybackChanged?(playback)
        if announce {
            onShowStarted?(config)
        }
    }

    // MARK: - Requests from outside the app's screens (Siri, Shortcuts, Spotlight)

    /// Plays a show and brings its screen up. Waits for the app to be connected first, because the
    /// request may be what launched it.
    func play(showID: String) async -> PlayOutcome {
        await bootstrap()
        guard phase == .ready, !needsPairing else { return .notConnected }
        guard let config = show(id: showID) else { return .unknownShow }
        if targetLights.isEmpty {
            await refresh()
        }
        guard !targetLights.isEmpty else {
            return connectionError == nil ? .noLights : .unreachable
        }
        path = [.show(config.id)]
        await start(config, announce: false)
        if config.pattern == .sound, microphoneDenied { return .microphoneDenied }
        return .started(show: config.name, place: isDemo ? nil : selectedGroup?.name, lights: targetLights.count)
    }

    /// Opens a show's screen without starting it. False when there is no such show or the app is not set up.
    func reveal(showID: String) async -> Bool {
        await bootstrap()
        guard phase == .ready, show(id: showID) != nil else { return false }
        path = [.show(showID)]
        return true
    }

    /// Stops the show and waits until the lights have been put back, for a caller the system may suspend
    /// as soon as it has its answer. Returns the name of the show that was stopped, or nil if none played.
    func stopAndSettle() async -> String? {
        guard let name = activeShow?.name else { return nil }
        stopShow()
        await queue?.settle(within: 5)
        return name
    }

    /// Sets how bright a show plays, in percent: the named show, or the one that is playing.
    /// Returns the show's name and the value that was kept, or nil when there is no such show.
    func setBrightness(percent: Int, showID: String?) -> (show: String, percent: Int)? {
        guard let id = showID ?? activeShowID, let config = show(id: id) else { return nil }
        var changed = tuning(for: id)
        changed.brightness = Double(percent) / 100
        setTuning(changed, for: id)
        return (config.name, Int((tuning(for: id).brightness * 100).rounded()))
    }

    /// Sets how fast a show plays, in percent of its own pace: the named show, or the one that is playing.
    /// Returns the show's name and the value that was kept, or nil when there is no such show.
    func setSpeed(percent: Int, showID: String?) -> (show: String, percent: Int)? {
        guard let id = showID ?? activeShowID, let config = show(id: id) else { return nil }
        var changed = tuning(for: id)
        changed.speed = Double(percent) / 100
        setTuning(changed, for: id)
        return (config.name, Int((tuning(for: id).speed * 100).rounded()))
    }

    func stopShow() {
        startToken += 1
        engine?.stop()
        engine = nil
        output = nil
        activeShowID = nil
        queue?.clear()
        if let snapshot, restoreOnStop, let queue {
            for command in Self.restoreCommands(for: snapshot) {
                queue.submit(command)
            }
        }
        snapshot = nil
        updateIdleTimer()
        updateMicrophone()
        playbackEnded()
    }

    /// On iOS the app can only send commands while it is in front, so a show pauses in the background.
    /// On a Mac a show carries on, and this is never told that the app left the front.
    func setForeground(_ isForeground: Bool) {
        if isForeground {
            engine?.resume()
        } else {
            engine?.pause()
        }
        updateMicrophone()
        if engine != nil {
            onPlaybackChanged?(playback)
        }
    }

    private func playbackEnded() {
        guard playingSince != nil else { return }
        playingSince = nil
        onPlaybackChanged?(nil)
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
        output?.forget(command)
        let hueError = error as? HueError
        if hueError == .unauthorized || hueError == .identityChanged {
            abandonShow()
            fail((hueError ?? .unauthorized).localizedDescription, needsPairing: true)
            return
        }
        consecutiveFailures += 1
        if consecutiveFailures >= Self.failureLimit, activeShowID != nil {
            abandonShow()
            fail(L10n.errorBridgeLost, needsPairing: false)
        }
    }

    /// Ends a show without trying to restore the lights, because the bridge is not listening.
    private func abandonShow() {
        startToken += 1
        engine?.stop()
        engine = nil
        output = nil
        activeShowID = nil
        queue?.clear()
        snapshot = nil
        consecutiveFailures = 0
        updateIdleTimer()
        updateMicrophone()
        playbackEnded()
    }

    private func updateIdleTimer() {
        Platform.showIsPlaying(activeShowID != nil, keepAwake: keepAwake)
    }

    // MARK: - Microphone

    /// Asks the person for the microphone if they were never asked, and remembers a no for the show's screen.
    private func microphoneAllowed() async -> Bool {
        let allowed = await microphone.requestAccess()
        microphoneDenied = !allowed
        return allowed
    }

    /// The microphone is on only while a show that follows sound plays and is not paused (on iOS: while
    /// the app is in front). It is taken and released here, after everything that starts, stops, pauses
    /// or resumes a show.
    private func updateMicrophone() {
        if let engine, engine.config.pattern == .sound, !engine.isPaused {
            microphone.start()
        } else {
            microphone.stop()
        }
    }
}

/// What the sheet that adds a show from a link starts with.
enum LinkEntry: Identifiable, Equatable {
    /// "Add from a link" on the home screen: nothing yet, the person pastes a link.
    case paste
    /// A link that came in from outside the app held this show.
    case offer(CustomShow)

    var id: String {
        switch self {
        case .paste: "paste"
        case .offer(let show): "offer " + ShowLink.json(for: show)
        }
    }
}
