import Foundation

/// What the Apple TV app was asked to show at launch, on the command line. Only in debug builds, and only
/// in demo mode: this is for taking the store's pictures and for tests, where nobody holds a remote.
///
///     -demo YES -screen home|show|settings -show aurora -autoplay YES -storeshots YES -sampleshow YES
enum TVLaunch {
    /// The pictures for the store must not say "demo".
    static var isForStorePictures: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "storeshots")
        #else
        false
        #endif
    }

    /// A room's name as the screens show it. In the store's pictures demo mode's one room has a name a
    /// person could have given theirs.
    static func name(of group: HueGroup) -> String {
        #if DEBUG
        if isForStorePictures, group.id == "demo" {
            return "Living room"
        }
        #endif
        return group.name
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
        let show = defaults.string(forKey: "show").flatMap(model.show(id:))
        switch defaults.string(forKey: "screen") {
        case "settings":
            model.path = [.settings]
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
    }
    #endif
}
