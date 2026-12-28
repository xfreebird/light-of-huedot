import Foundation

// The Apple TV app has start arguments of its own, for the screens it has. The Linux app is built from this
// file too: it reads `--screen`, `--show` and `--autoplay` into the same three values.
#if os(iOS) || os(macOS) || os(visionOS) || os(Linux)

/// Start arguments that open the app on one screen, so that its pictures for the stores can be taken
/// without a hand on the device:
///
///     -screen home|show|editor|settings|import
///     -show <id>       a built-in show (`aurora`, `ocean`, …), or `custom` for a show of the kind people make
///     -autoplay YES    the show is playing when the app is up
///
/// They go beside `-demo YES`, `-appearance light|dark|system` and `-storeshots YES`. Only a build made for
/// development listens to them, and only in demo mode, where a show plays on the screen and nowhere else:
/// the app people get ignores them, and no argument can reach a light.
struct PictureArguments: Equatable {
    enum Screen: String, CaseIterable {
        case home, show, editor, settings
        /// The sheet that offers a show which came in a link.
        case link = "import"
    }

    var screen = Screen.home
    /// What `-show` named, as it was typed; nil when it was not given.
    var show: String?
    var autoplay = false

    init(screen: Screen = .home, show: String? = nil, autoplay: Bool = false) {
        self.screen = screen
        self.show = show
        self.autoplay = autoplay
    }

    /// The arguments the app was started with; nil when none of the three was among them. A screen that
    /// does not exist counts as the home screen.
    init?(defaults: UserDefaults) {
        let screen = defaults.string(forKey: "screen")
        let show = defaults.string(forKey: "show")
        let autoplay = defaults.bool(forKey: "autoplay")
        guard screen != nil || show != nil || autoplay else { return nil }
        self.init(screen: screen.flatMap(Screen.init(rawValue:)) ?? .home, show: show, autoplay: autoplay)
    }

    /// What `-show` is given to stand for a show the person made.
    static let customShow = "custom"

    /// A show of the kind people make in the editor: four steps, two of them with a colour for each light.
    /// With `-show custom` it is on the screens for one run of the app and is not stored.
    static let sample = CustomShow(id: CustomShow.idPrefix + "picture-sample", name: "Evening glow", steps: [
        TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [
            StepColor(hue: 0.083, saturation: 0.75, brightness: 0.9),
            StepColor(hue: 0.95, saturation: 0.6, brightness: 0.9),
            StepColor(hue: 0.75, saturation: 0.7, brightness: 0.9),
        ]),
        TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [StepColor(hue: 0.95, saturation: 0.6, brightness: 0.85)]),
        TimelineStep(durationMs: 5_000, fadeMs: 2_500, colors: [
            StepColor(hue: 0.75, saturation: 0.7, brightness: 0.8),
            StepColor(hue: 0.62, saturation: 0.75, brightness: 0.7),
        ]),
        TimelineStep(durationMs: 6_000, fadeMs: 3_000, colors: [StepColor(hue: 0.62, saturation: 0.8, brightness: 0.45)]),
    ])

    /// Called once the app has loaded what it remembered. In the app people get this does nothing.
    @MainActor
    static func apply(to model: AppModel, defaults: UserDefaults = .standard) async {
        #if DEBUG
        await PictureArguments(defaults: defaults)?.apply(to: model)
        #endif
    }

    #if DEBUG
    @MainActor
    func apply(to model: AppModel) async {
        // Only where a show plays on the screen and nowhere else.
        guard model.isDemo, model.phase == .ready else { return }
        var named: ShowConfig?
        if show == Self.customShow {
            model.showForPictures(Self.sample)
            named = model.show(id: Self.sample.id)
        } else if let show {
            named = model.show(id: show)
        }
        // A name that is no show's is passed over, like no name at all.
        let config = named ?? ShowCatalog.all.first
        switch screen {
        case .home:
            model.path = []
        case .show:
            if let config {
                model.path = [.show(config.id)]
            }
        case .editor:
            // Only a show the person made can be changed; for any other the editor opens on a new show.
            model.path = [.editor(named.flatMap { model.customShow(id: $0.id) }?.id)]
        case .settings:
            model.path = [.settings]
        case .link:
            model.linkEntry = .offer(Self.sample)
        }
        // The show that follows sound is left out: it would ask for the microphone and listen.
        if autoplay, let config, config.pattern != .sound {
            await model.start(config, announce: false)
        }
    }
    #endif
}

#endif
