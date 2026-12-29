import Foundation

/// What the Apple TV app was asked to show at launch, on the command line. Only in debug builds, and only
/// in demo mode: this is for taking the store's pictures and for tests, where nobody holds a remote.
///
///     -demo YES -screen home|show|settings|bridge|connect -demoBridges 2 -show aurora -autoplay YES -storeshots YES -sampleshow YES
///     -place room|kitchen|bedroom -playing kitchen=campfire,bedroom=ocean -sound tone|<path>|none
///     -carried kitchen=campfire -refused YES
///
/// `-place` makes one of demo mode's three places the current one; `-playing` starts shows in demo places
/// before anything else, in the order given. `-sound` gives the show of `-show` a sound as iCloud would
/// have brought it (`tone` is a short tone the app makes itself), or takes it away with `none`: an Apple
/// TV has no other way to come by one without an iCloud account.
/// `-demoBridges 2` starts demo mode with two bridges (spec/bridges.md, section 6); `-screen bridge` is the
/// search for one more, and `-screen connect` the first screen, neither of which asks the network then.
/// `-carried` shows places as the Hue Bridge carrying their show on, and `-refused YES` shows Settings as
/// it is after a bridge could not: demo mode has no bridge, so these stand in for one, for this run only.
enum TVLaunch {
    /// The pictures for the store must not say "demo".
    static var isForStorePictures: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "storeshots")
        #else
        false
        #endif
    }

    /// A room's name as the screens show it. In the store's pictures demo mode's places have names a
    /// person could have given theirs.
    @MainActor
    static func name(of group: HueGroup, in model: AppModel) -> String {
        #if DEBUG
        if isForStorePictures {
            switch group.id {
            case DemoPlace.room.groupID: return "Living room"
            case DemoPlace.kitchen.groupID: return "Kitchen"
            case DemoPlace.bedroom.groupID: return "Bedroom"
            default: break
            }
        }
        #endif
        return model.name(of: group)
    }

    #if DEBUG
    @MainActor
    static func apply(to model: AppModel) async {
        let defaults = UserDefaults.standard
        guard model.isDemo, model.phase == .ready else { return }
        if defaults.bool(forKey: "sampleshow"), model.customShows.isEmpty {
            // Stands for a show that arrived through iCloud. A release build has no way to add one.
            model.save(CustomShow(id: CustomShow.idPrefix + "sample", name: "Evening glow", steps: [
                TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [
                    StepColor(hue: 0.083, saturation: 0.75, brightness: 0.9),
                    StepColor(hue: 0.95, saturation: 0.6, brightness: 0.9),
                    StepColor(hue: 0.75, saturation: 0.7, brightness: 0.9),
                ]),
                TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [StepColor(hue: 0.95, saturation: 0.6, brightness: 0.85)]),
                TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [StepColor(hue: 0.75, saturation: 0.7, brightness: 0.8)]),
            ]))
        }
        if let place = defaults.string(forKey: "place").flatMap({ DemoPlace(rawValue: $0.lowercased()) }) {
            model.select(groupID: place.groupID)
        }
        for (place, showID) in DemoPlace.plays(from: defaults.string(forKey: "playing") ?? "") {
            if let playing = model.show(id: showID), playing.pattern != .sound {
                await model.start(playing, in: place.groupID, announce: false)
            }
        }
        let show = defaults.string(forKey: "show").flatMap(model.show(id:))
        if let sound = defaults.string(forKey: "sound"), let show {
            await give(sound, to: show, in: model)
        }
        switch defaults.string(forKey: "screen") {
        case "settings":
            model.path = [.settings]
        case "bridge":
            model.path = [.settings, .addBridge]
        case "connect":
            model.showConnectForPictures()
        case "show":
            if let show {
                model.path = [.show(show.id)]
            }
        default:
            break
        }
        if defaults.bool(forKey: "autoplay"), let show, show.pattern != .sound {
            await model.start(show, announce: false)
        }
        // Places shown as the Hue Bridge carrying their show on, and Settings after a bridge could not
        // (spec/on-the-bridge.md): demo mode has no bridge, so these stand in for one.
        for (place, showID) in DemoPlace.plays(from: defaults.string(forKey: "carried") ?? "") {
            model.showAsCarried(showID: showID, in: place.groupID)
        }
        if defaults.bool(forKey: "refused") {
            model.showCarryOnRefused()
        }
    }

    @MainActor
    private static func give(_ sound: String, to show: ShowConfig, in model: AppModel) async {
        switch sound {
        case "none":
            await model.soundArrived(from: nil, for: show.id)
        case "tone":
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Test tone.wav")
            guard (try? SoundLibrary.testTone().write(to: file)) != nil else { return }
            await model.soundArrived(from: file, for: show.id)
            try? FileManager.default.removeItem(at: file)
        default:
            await model.soundArrived(from: URL(fileURLWithPath: sound), for: show.id)
        }
    }
    #endif
}
