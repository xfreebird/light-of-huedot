import Foundation
import Observation

/// What the watch app knows and what it can ask for. Everything it shows comes from the iPhone app.
@MainActor
@Observable
final class WatchRemote {
    /// What the iPhone app last said. Nil until it has said anything.
    private(set) var state: WatchState?
    /// Whether the iPhone can be asked right now.
    private(set) var isReachable = false
    /// The show that was asked for and is not answered yet.
    private(set) var startingID: String?
    /// Why the last request did not work, when the screen does not already say it.
    var notice: String?
    /// Whether the screen of a show that plays is open.
    var showsPlayer = false
    /// The place whose show that screen is for. Nil means the one that was started last.
    private(set) var playerPlaceID: String?

    @ObservationIgnored private let link: WatchPhoneLink
    @ObservationIgnored private var started = false
    /// Brightness turned on the crown and not sent yet.
    @ObservationIgnored private var unsentBrightness: Int?
    @ObservationIgnored private var brightnessTask: Task<Void, Never>?
    /// While the crown is being turned, what the iPhone says about brightness is behind.
    @ObservationIgnored private var brightnessTurnedAt = Date.distantPast

    init(link: WatchPhoneLink) {
        self.link = link
    }

    /// Call when the app comes on screen: the first time it connects, every time it asks how things stand.
    func wake() {
        if !started {
            started = true
            link.onState = { [weak self] in self?.take($0) }
            link.onReachable = { [weak self] reachable in
                self?.noteReach()
                if reachable {
                    self?.ask()
                }
            }
            link.start()
            noteReach()
        }
        ask()
    }

    /// The place whose show the open screen is for: the one that was chosen, or else the one whose show
    /// was started last. Nil when nothing plays.
    var shown: WatchState.Playing? {
        guard let sessions = state?.sessions else { return nil }
        return sessions.first { $0.placeID == playerPlaceID } ?? sessions.last
    }

    func play(_ show: WatchState.Show) {
        guard startingID == nil else { return }
        startingID = show.id
        Task {
            let reply = await link.send(.play(show.id))
            startingID = nil
            settle(reply)
            // The iPhone app plays it in its current place: that is the place to show.
            if case .done(let state) = reply, let started = state.sessions.last(where: { $0.showID == show.id }) {
                open(started)
            }
        }
    }

    /// Opens the screen of the show that plays in one place.
    func open(_ session: WatchState.Playing) {
        playerPlaceID = session.placeID
        showsPlayer = true
    }

    /// Stops the show of the place on the open screen.
    func stop() {
        guard let shown else { return }
        // An iPhone app from before several places could play has no places to name: it stops its one show.
        let place = shown.placeID.isEmpty ? nil : shown.placeID
        Task {
            settle(await link.send(.stop(place: place)))
        }
    }

    /// Stops the shows of every place.
    func stopAll() {
        Task {
            settle(await link.send(.stop()))
        }
    }

    /// Called as the crown turns. What is shown follows at once; the iPhone is told a few times a second.
    func setBrightness(_ percent: Int) {
        let percent = WatchWire.clamp(percent, to: WatchWire.brightnessRange)
        guard let shown, percent != shown.brightness else { return }
        let show = shown.showID
        keep(brightness: percent, ofShow: show)
        brightnessTurnedAt = Date()
        unsentBrightness = percent
        guard brightnessTask == nil else { return }
        brightnessTask = Task {
            while let next = unsentBrightness {
                unsentBrightness = nil
                settle(await link.send(.brightness(next, show: show)), keepBrightness: true)
                try? await Task.sleep(for: .milliseconds(200))
            }
            brightnessTask = nil
        }
    }

    /// One step slower or faster.
    func changeSpeed(up: Bool) {
        guard let shown else { return }
        let next = WatchWire.clamp(shown.speed + (up ? WatchWire.speedStep : -WatchWire.speedStep), to: WatchWire.speedRange)
        guard next != shown.speed else { return }
        let show = shown.showID
        // Speed belongs to the show, so it changes wherever that show plays.
        for index in (state?.sessions ?? []).indices where state?.sessions[index].showID == show {
            state?.sessions[index].speed = next
        }
        Task {
            settle(await link.send(.speed(next, show: show)))
        }
    }

    /// Brightness belongs to the show, so it changes wherever that show plays.
    private func keep(brightness: Int, ofShow show: String) {
        for index in (state?.sessions ?? []).indices where state?.sessions[index].showID == show {
            state?.sessions[index].brightness = brightness
        }
    }

    private func ask() {
        Task {
            // No answer here is nothing to report: the screen says that the iPhone is out of reach.
            if let reply = await link.send(.state) {
                take(reply.state)
            }
            noteReach()
        }
    }

    private func noteReach() {
        if isReachable != link.isReachable {
            isReachable = link.isReachable
        }
    }

    private func take(_ next: WatchState, keepBrightness: Bool = false) {
        var next = next
        if let state, keepBrightness || Date().timeIntervalSince(brightnessTurnedAt) < 1.5 {
            // While the crown turns, what it shows is ahead of what the iPhone says.
            for index in next.sessions.indices {
                if let own = state.sessions.first(where: { $0.showID == next.sessions[index].showID }) {
                    next.sessions[index].brightness = own.brightness
                }
            }
        }
        let isFirst = state == nil
        // Every write redraws what reads the value, so only real changes are written.
        if state != next {
            state = next
        }
        if let playerPlaceID, !next.sessions.contains(where: { $0.placeID == playerPlaceID }) {
            // The show of the place on the open screen ended: back to the list, where the others are.
            self.playerPlaceID = nil
            if showsPlayer {
                showsPlayer = false
            }
        }
        if next.sessions.isEmpty {
            if showsPlayer {
                showsPlayer = false
            }
        } else if isFirst, next.sessions.count == 1 {
            // The app was opened while a show plays: that show is what the person came for. With shows
            // in several places the list comes first, which says what plays where.
            showsPlayer = true
        }
    }

    private func settle(_ reply: WatchReply?, keepBrightness: Bool = false) {
        noteReach()
        guard let reply else {
            // The screen says so itself once the iPhone counts as out of reach; until then, say it here.
            if isReachable {
                notice = L10n.watchRefusedFailed
            }
            return
        }
        take(reply.state, keepBrightness: keepBrightness)
        guard case .refused(let why, let state) = reply else { return }
        switch why {
        case .notOnScreen where !state.isOnScreen && !state.startsOffScreen, .notConnected where state.link == .noBridge:
            // The list's first row says this already.
            break
        case .notOnScreen: notice = L10n.watchOpenOnIphone
        case .notConnected: notice = L10n.watchNoBridge
        case .unknownShow: notice = L10n.watchRefusedUnknownShow
        case .noLights: notice = L10n.watchRefusedNoLights
        case .unreachable: notice = L10n.watchRefusedUnreachable
        case .microphoneDenied: notice = L10n.watchRefusedMicrophone
        case .notPlaying, .unknownCommand: notice = L10n.watchRefusedFailed
        }
    }
}
