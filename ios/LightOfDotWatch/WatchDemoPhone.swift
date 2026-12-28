#if DEBUG
import Foundation

/// An iPhone that is not there: it answers as the iPhone app would in demo mode, with the built-in shows
/// and one the person made. For the store's pictures and for tests (`-demo YES`). It plays nothing, one
/// show, or with `places` true a show in each of two places.
@MainActor
final class WatchDemoPhone: WatchPhoneLink {
    var onState: ((WatchState) -> Void)?
    var onReachable: ((Bool) -> Void)?
    let isReachable = true
    private var state: WatchState

    /// The place a show asked for from the watch plays in, as the iPhone app's current place.
    private static let currentPlace = (id: "living", name: "Living room")

    init(playing: Bool, places: Bool = false) {
        var sessions: [WatchState.Playing] = []
        if playing || places {
            sessions.append(.init(placeID: Self.currentPlace.id, place: Self.currentPlace.name, showID: "sunset", brightness: 80))
        }
        if places {
            sessions.append(.init(placeID: "kitchen", place: "Kitchen", showID: "campfire", brightness: 60))
        }
        state = WatchState(
            shows: [
                .init(id: "aurora", name: L10n.catalogAuroraName, colors: [0x00E5A0, 0x00B8D9, 0x7C4DFF, 0x1DE9B6, 0xB388FF], isCustom: false),
                .init(id: "sunset", name: L10n.catalogSunsetName, colors: [0xFFB347, 0xFF7043, 0xE91E63, 0x8E24AA, 0xFF8A65], isCustom: false),
                .init(id: "ocean", name: L10n.catalogOceanName, colors: [0x0D47A1, 0x0288D1, 0x00BCD4, 0x26C6DA, 0x1565C0], isCustom: false),
                .init(id: "rainbow", name: L10n.catalogRainbowName, colors: [0xFF0000, 0xFF8000, 0xFFE600, 0x00D94A, 0x00C8FF, 0x2B50FF], isCustom: false),
                .init(id: "campfire", name: L10n.catalogCampfireName, colors: [0xFF6A00, 0xFF8C1A, 0xFFB347, 0xE64A19], isCustom: false),
                .init(id: "starlight", name: L10n.catalogStarlightName, colors: [0xFFFFFF, 0xFFF3D6, 0xCFE3FF], isCustom: false),
                .init(id: "zen", name: L10n.catalogZenName, colors: [0xFFD9A0, 0xFFC4B0, 0xE0C3FC, 0xBDE0FE], isCustom: false),
                .init(id: "meditation", name: L10n.catalogMeditationName, colors: [0x3D2C8D, 0x5B3FA8, 0x7E57C2, 0x2C3E91, 0x9C6ADE], isCustom: false),
                .init(id: "custom-sample", name: "Evening glow", colors: [0xE6A23A, 0xE65C8A, 0xA245E6], isCustom: true),
            ],
            link: .ready,
            isOnScreen: true,
            playingID: sessions.first?.showID,
            brightness: 80,
            speed: 100,
            place: Self.currentPlace.name,
            lights: 6,
            sessions: sessions
        )
    }

    func start() {
        onReachable?(true)
        onState?(state)
    }

    func send(_ command: WatchCommand) async -> WatchReply? {
        switch command {
        case .state:
            break
        case .play(let id):
            guard state.shows.contains(where: { $0.id == id }) else { return .refused(.unknownShow, state) }
            // In the current place, where it replaces what played; as the newest it goes to the end.
            state.sessions.removeAll { $0.placeID == Self.currentPlace.id }
            state.sessions.append(.init(placeID: Self.currentPlace.id, place: Self.currentPlace.name, showID: id, brightness: 80))
        case .stop(let place):
            state.sessions.removeAll { place == nil || $0.placeID == place }
        case .brightness(let percent, let show):
            guard let id = show ?? state.playingID, state.sessions.contains(where: { $0.showID == id }) else {
                return .refused(.notPlaying, state)
            }
            for index in state.sessions.indices where state.sessions[index].showID == id {
                state.sessions[index].brightness = WatchWire.clamp(percent, to: WatchWire.brightnessRange)
            }
        case .speed(let percent, let show):
            guard let id = show ?? state.playingID, state.sessions.contains(where: { $0.showID == id }) else {
                return .refused(.notPlaying, state)
            }
            for index in state.sessions.indices where state.sessions[index].showID == id {
                state.sessions[index].speed = WatchWire.clamp(percent, to: WatchWire.speedRange)
            }
        }
        // Where there is room for one: the show of the current place, or else the one started last.
        let lead = state.sessions.first { $0.placeID == Self.currentPlace.id } ?? state.sessions.last
        state.playingID = lead?.showID
        state.brightness = lead?.brightness ?? 80
        state.speed = lead?.speed ?? 100
        return .done(state)
    }
}
#endif
