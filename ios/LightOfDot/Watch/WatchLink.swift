#if os(iOS)
import Foundation
import Observation
import UIKit
import WatchConnectivity

/// The part of WatchConnectivity the link uses, so that tests can stand in for it.
protocol WatchSession: AnyObject {
    /// Whether there is a watch with the app on it to tell anything.
    var canSend: Bool { get }
    func updateApplicationContext(_ applicationContext: [String: Any]) throws
}

extension WCSession: WatchSession {
    var canSend: Bool {
        activationState == .activated && isPaired && isWatchAppInstalled
    }
}

/// The iPhone app's side of the Apple Watch app (the form of the messages is in Shared/WatchMessage.swift).
///
/// It tells the watch which shows there are and what is playing in which place, and it answers what the
/// watch asks for.
/// What the watch sends is a request. The link checks each one: with this app off screen a show is started
/// only if the Hue Bridge can carry it on from the first moment (spec/on-the-bridge.md, section 4), so
/// nothing is ever left waiting for the app because a message arrived in the background; a show the app
/// does not have is refused; brightness and speed are brought into range.
@MainActor
final class WatchLink {
    private let model: AppModel
    private let session: WatchSession?
    /// Whether the app is the one the person is looking at, as UIKit sees it at this moment.
    private let isActive: () -> Bool
    /// Set by the app's own coming and going, which arrives a moment before `isActive` changes.
    private(set) var isOnScreen: Bool
    private var lastSent: WatchState?
    private var observers: [NSObjectProtocol] = []
    private var receiver: Receiver?

    /// The one the running app uses. Kept here so it lives as long as the app.
    private(set) static var shared: WatchLink?

    /// Call once, when the app starts. Does nothing where there can be no watch (an iPad).
    static func connect(_ model: AppModel) {
        guard shared == nil, WCSession.isSupported() else { return }
        let session = WCSession.default
        let link = WatchLink(model: model, session: session) {
            UIApplication.shared.applicationState == .active
        }
        let receiver = Receiver(link: link)
        link.receiver = receiver
        session.delegate = receiver
        session.activate()
        link.followTheApp()
        link.followTheModel()
        shared = link
    }

    /// A link starts as "not on screen": the app is told when it comes on screen, and UIKit must not be
    /// asked while the app is still starting.
    init(model: AppModel, session: WatchSession?, isOnScreen: Bool = false, isActive: @escaping () -> Bool) {
        self.model = model
        self.session = session
        self.isActive = isActive
        self.isOnScreen = isOnScreen
    }

    // MARK: - What the watch is told

    var state: WatchState {
        let ready = model.phase == .ready && !model.needsPairing
        // Where there is room for one: the show of the current place, or else the one started last.
        let lead = model.leadingSession
        let playing = lead?.show.id
        let places = model.placeList
        let tuning = playing.map(model.tuning(for:)) ?? ShowTuning()
        return WatchState(
            shows: (ShowCatalog.all + model.customShows.map(\.config)).map {
                WatchState.Show(id: $0.id, name: $0.name, colors: $0.palette.map(Self.hex), isCustom: $0.isCustom)
            },
            link: !ready ? .noBridge : model.isDemo ? .demo : .ready,
            isOnScreen: isOnScreen,
            startsOffScreen: model.startsWithoutTheApp,
            playingID: playing,
            isPaused: lead?.isPaused ?? false,
            isOnBridge: lead?.isOnBridge ?? false,
            brightness: Int((tuning.clamped.brightness * 100).rounded()),
            speed: Int((tuning.clamped.speed * 100).rounded()),
            place: model.isDemo ? nil : model.selectedPlaceName,
            lights: model.targetLights.count,
            sessions: model.sessions.map { session in
                let tuning = model.tuning(for: session.show.id).clamped
                return WatchState.Playing(
                    placeID: session.place.id,
                    place: session.place.name,
                    showID: session.show.id,
                    isPaused: session.isPaused,
                    isOnBridge: session.isOnBridge,
                    brightness: Int((tuning.brightness * 100).rounded()),
                    speed: Int((tuning.speed * 100).rounded()),
                    bridge: places.bridgeName(session.place.bridgeID)
                )
            },
            bridges: places.several ? places.sections.map(\.name) : []
        ).bounded
    }

    /// Sends the state as the application context if it changed. The watch gets the latest one whenever it
    /// next runs; states in between are of no use to it.
    func publish() {
        let state = state
        guard state != lastSent, let session, session.canSend else { return }
        do {
            try session.updateApplicationContext(state.dictionary)
            lastSent = state
        } catch {
            // No watch at this moment. The next change, or the watch's own question, brings it up to date.
        }
    }

    /// The watch app was installed, or the session came up: what was sent before may never have arrived.
    func sessionChanged() {
        lastSent = nil
        publish()
    }

    func setOnScreen(_ onScreen: Bool) {
        isOnScreen = onScreen
        publish()
    }

    // MARK: - What the watch asks for

    /// Answers one message from the watch. Always with a reply in the form of `WatchReply`.
    func answer(_ message: [String: Any]) async -> [String: Any] {
        // The message may be what started the app: what it remembered, the places the Hue Bridge
        // carries among it, is looked at first.
        model.beginBootstrap()
        let reply = await handle(WatchCommand(dictionary: message))
        publish()
        return reply.dictionary
    }

    func handle(_ command: WatchCommand?) async -> WatchReply {
        guard let command else { return .refused(.unknownCommand, state) }
        switch command {
        case .state:
            return .done(state)

        case .play(let id):
            // First of all: from the background only what the Hue Bridge carries on from the start.
            // Anything else would wait, unseen, for the app to come on screen.
            guard (isOnScreen && isActive()) || model.startsWithoutTheApp(showID: id) else {
                return .refused(.notOnScreen, state)
            }
            guard model.show(id: id) != nil else { return .refused(.unknownShow, state) }
            let outcome = await model.play(showID: id)
            // The show was to go on without the app, and the bridge did not take it. Nothing is left
            // waiting, unseen, for the app to be opened: the lights are put back.
            if case .started = outcome, let placeID = model.selectedGroup?.id, model.waitsForTheApp(placeID: placeID) {
                await model.stopAndSettle(placeID: placeID)
                return .refused(.unreachable, state)
            }
            switch outcome {
            case .started: return .done(state)
            case .notConnected: return .refused(.notConnected, state)
            case .unreachable: return .refused(.unreachable, state)
            case .noLights: return .refused(.noLights, state)
            case .unknownShow: return .refused(.unknownShow, state)
            // The watch names no place, so this does not come; if it did, there would be nothing to play on.
            case .unknownPlace: return .refused(.noLights, state)
            case .microphoneDenied: return .refused(.microphoneDenied, state)
            }

        case .stop(let place):
            // Stopping is always allowed: it ends what this app is doing and starts nothing. Without a
            // place it ends every show; a place where nothing plays ends nothing. Off screen the system
            // may suspend the app as soon as it has answered, so the lights are put back first, also
            // those of a show the Hue Bridge carries on.
            if isOnScreen {
                if let place {
                    model.stop(placeID: place)
                } else {
                    model.stopAll()
                }
            } else {
                await model.stopAndSettle(placeID: place)
            }
            return .done(state)

        case .brightness(let percent, let show):
            guard let id = playingShow(show) else { return .refused(.notPlaying, state) }
            _ = model.setBrightness(percent: WatchWire.clamp(percent, to: WatchWire.brightnessRange), showID: id)
            return .done(state)

        case .speed(let percent, let show):
            guard let id = playingShow(show) else { return .refused(.notPlaying, state) }
            _ = model.setSpeed(percent: WatchWire.clamp(percent, to: WatchWire.speedRange), showID: id)
            return .done(state)
        }
    }

    /// Brightness and speed belong to a show that plays: the one named, if it plays somewhere, or else
    /// the one of the current place. Nil when that is none.
    private func playingShow(_ named: String?) -> String? {
        guard let named else { return model.leadingSession?.show.id }
        return model.isPlaying(showID: named) ? named : nil
    }

    // MARK: - Keeping up

    private func followTheApp() {
        let center = NotificationCenter.default
        let changes: [(Notification.Name, Bool)] = [
            (UIApplication.didBecomeActiveNotification, true),
            (UIApplication.willResignActiveNotification, false),
            (UIApplication.didEnterBackgroundNotification, false),
        ]
        observers = changes.map { name, onScreen in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.setOnScreen(onScreen)
                }
            }
        }
    }

    /// Publishes again whenever something the state is made of changes. The model's own callbacks belong
    /// to Siri and to the Live Activity, so this watches the values themselves.
    private func followTheModel() {
        withObservationTracking {
            _ = state
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.publish()
                self?.followTheModel()
            }
        }
        publish()
    }

    private static func hex(_ color: RGB) -> Int {
        func part(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return part(color.r) << 16 | part(color.g) << 8 | part(color.b)
    }

    /// WatchConnectivity calls its delegate on a queue of its own; this takes the calls to the main actor.
    private final class Receiver: NSObject, WCSessionDelegate {
        private weak var link: WatchLink?

        init(link: WatchLink) {
            self.link = link
        }

        func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
            Task { @MainActor [link] in link?.sessionChanged() }
        }

        func sessionDidBecomeInactive(_ session: WCSession) {}

        /// The person switched to another watch: start again for that one.
        func sessionDidDeactivate(_ session: WCSession) {
            session.activate()
        }

        func sessionWatchStateDidChange(_ session: WCSession) {
            Task { @MainActor [link] in link?.sessionChanged() }
        }

        func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
            // The dictionary holds property-list values only; it is handed over as it came.
            nonisolated(unsafe) let message = message
            nonisolated(unsafe) let replyHandler = replyHandler
            Task { @MainActor [link] in
                guard let link else {
                    replyHandler([:])
                    return
                }
                // Off screen a show is handed over to the Hue Bridge, or its lights are put back,
                // before the answer goes out: the system is asked for the time that takes.
                BackgroundTime.run {
                    replyHandler(await link.answer(message))
                }
            }
        }

        /// A message that wants no reply is handled all the same.
        func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
            nonisolated(unsafe) let message = message
            Task { @MainActor [link] in
                BackgroundTime.run {
                    _ = await link?.answer(message)
                }
            }
        }
    }
}
#endif
