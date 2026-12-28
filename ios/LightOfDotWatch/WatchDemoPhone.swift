#if DEBUG
import Foundation

/// An iPhone that is not there: it answers as the iPhone app would in demo mode, with the built-in shows
/// and one the person made. For the store's pictures and for tests (`-demo YES`).
@MainActor
final class WatchDemoPhone: WatchPhoneLink {
    var onState: ((WatchState) -> Void)?
    var onReachable: ((Bool) -> Void)?
    let isReachable = true
    private var state: WatchState

    init(playing: Bool) {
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
            playingID: playing ? "sunset" : nil,
            brightness: 80,
            speed: 100,
            place: "Living room",
            lights: 6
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
            state.playingID = id
        case .stop:
            state.playingID = nil
        case .brightness(let percent):
            guard state.playingID != nil else { return .refused(.notPlaying, state) }
            state.brightness = WatchWire.clamp(percent, to: WatchWire.brightnessRange)
        case .speed(let percent):
            guard state.playingID != nil else { return .refused(.notPlaying, state) }
            state.speed = WatchWire.clamp(percent, to: WatchWire.speedRange)
        }
        return .done(state)
    }
}
#endif
