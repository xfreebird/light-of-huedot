import Foundation

// The Apple TV app has start arguments of its own, for the screens it has. The Linux app is built from this
// file too: it reads `--screen`, `--show` and `--autoplay` into the same three values.
#if os(iOS) || os(macOS) || os(visionOS) || os(Linux)

/// Start arguments that open the app on one screen, so that its pictures for the stores can be taken
/// without a hand on the device:
///
///     -screen home|show|editor|settings|import|places|sound|connect|bridge|pair
///     -show <id>       a built-in show (`aurora`, `ocean`, …), or `custom` for a show of the kind people make
///     -autoplay YES    the show is playing when the app is up
///     -place <name>    the place the screens act on: `room`, `kitchen` or `bedroom`, demo mode's three
///     -playing <list>  what plays in which place when the app is up, started in this order:
///                      `kitchen=campfire,bedroom=ocean`
///     -carried <list>  the same, for places that are shown as the Hue Bridge carrying their show on
///                      while the app could not play (spec/on-the-bridge.md). Demo mode has no bridge
///                      that could, so this stands in for one; nothing of it is kept beyond the run
///     -refused YES     Settings as it is after a bridge could not carry a show on
///     -sound <path>    gives the show of `-show` the audio file at this path as its sound, as if it had
///                      been picked; `tone` for a short tone the app makes itself; `none` takes that
///                      file away; `off` and `on` turn the switch of a built-in show's sound
///     -linksound <path>  stands in for the website: with `-screen import` the show on offer comes with
///                      the audio file at this path as its sound; with `-screen show` the show of `-show`
///                      is as if it had just been added with it. `offline` for a website that does not
///                      answer, `none` to take such an offer away again (see `StandInSoundSite`)
///
/// They go beside `-demo YES`, `-demoBridges 2` (demo mode with two bridges, see spec/bridges.md), `-appearance light|dark|system` and `-storeshots YES`. Only a build made for
/// development listens to them, and only in demo mode, where a show plays on the screen and nowhere else:
/// the app people get ignores them, and no argument can reach a light.
struct PictureArguments: Equatable {
    enum Screen: String, CaseIterable {
        case home, show, editor, settings
        /// The sheet that offers a show which came in a link.
        case link = "import"
        /// The home screen with the list of places up.
        case places
        /// A show's screen, moved up to its sound.
        case sound
        /// The first screen, the search for one more bridge, and the screen that waits for a bridge's
        /// button. In demo mode they find the bridges of demo mode and ask nothing on the network.
        case connect, bridge, pair
    }

    var screen = Screen.home
    /// What `-show` named, as it was typed; nil when it was not given.
    var show: String?
    var autoplay = false
    /// What `-place` named: the demo place the screens act on; nil when it was not given or names none.
    var place: DemoPlace?
    /// What `-playing` listed, as it was typed: the demo places that play when the app is up.
    var playing: String?
    /// What `-carried` listed, as it was typed: the demo places shown as carried on by the bridge.
    var carried: String?
    /// `-refused YES`: Settings says that the bridge could not carry a show on.
    var refused = false
    /// What `-sound` named: a path, `tone`, `none`, `off` or `on`; nil when it was not given.
    var sound: String?
    /// What `-linksound` named: a path, `offline` or `none`; nil when it was not given.
    var linkSound: String?

    init(
        screen: Screen = .home, show: String? = nil, autoplay: Bool = false, place: DemoPlace? = nil,
        playing: String? = nil, carried: String? = nil, refused: Bool = false, sound: String? = nil, linkSound: String? = nil
    ) {
        self.screen = screen
        self.show = show
        self.autoplay = autoplay
        self.place = place
        self.playing = playing
        self.carried = carried
        self.refused = refused
        self.sound = sound
        self.linkSound = linkSound
    }

    /// The arguments the app was started with; nil when none of them was given. A screen that does not
    /// exist counts as the home screen.
    init?(defaults: UserDefaults) {
        let screen = defaults.string(forKey: "screen")
        let show = defaults.string(forKey: "show")
        let autoplay = defaults.bool(forKey: "autoplay")
        let place = defaults.string(forKey: "place")
        let playing = defaults.string(forKey: "playing")
        let carried = defaults.string(forKey: "carried")
        let refused = defaults.bool(forKey: "refused")
        let sound = defaults.string(forKey: "sound")
        let linkSound = defaults.string(forKey: "linksound")
        guard screen != nil || show != nil || autoplay || place != nil || playing != nil || carried != nil || refused
            || sound != nil || linkSound != nil
        else { return nil }
        self.init(
            screen: screen.flatMap(Screen.init(rawValue:)) ?? .home,
            show: show,
            autoplay: autoplay,
            place: place.flatMap { DemoPlace(rawValue: $0.lowercased()) },
            playing: playing,
            carried: carried,
            refused: refused,
            sound: sound,
            linkSound: linkSound
        )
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
        // In place of the website, for this run of the app: no start argument ever asks the real one.
        let site = linkSound.flatMap { $0 == StandInSoundSite.none ? nil : StandInSoundSite($0) }
        if let site {
            model.soundFetcher = site
        }
        switch screen {
        case .home:
            model.path = []
        case .show, .sound:
            if let config {
                model.opensAtSound = screen == .sound
                model.path = [.show(config.id)]
            }
        case .editor:
            // Only a show the person made can be changed; for any other the editor opens on a new show.
            model.path = [.editor(named.flatMap { model.customShow(id: $0.id) }?.id)]
        case .settings:
            model.path = [.settings]
        case .connect:
            model.showConnectForPictures()
        case .bridge:
            model.path = [.settings, .addBridge]
        case .pair:
            model.path = [.settings, .addBridge, .pair(DemoBridge.first.discovered)]
        case .link:
            model.linkEntry = .offer(Self.sample, sound: site?.sound)
        case .places:
            model.path = []
            model.showsPlaces = true
        }
        if let place {
            model.select(groupID: place.groupID)
        }
        if let sound, let config {
            await Self.give(sound, to: config, in: model)
        }
        if screen != .link, let config {
            if linkSound == StandInSoundSite.none {
                model.leaveOfferedSound(for: config.id)
            } else if let offered = site?.sound {
                model.fetchSound(offered, for: config.id)
            }
        }
        // The show that follows sound is left out: it would ask for the microphone and listen.
        for (place, showID) in DemoPlace.plays(from: playing ?? "") {
            if let playing = model.show(id: showID), playing.pattern != .sound {
                await model.start(playing, in: place.groupID, announce: false)
            }
        }
        if autoplay, let config, config.pattern != .sound {
            await model.start(config, announce: false)
        }
        // After everything that plays: a place that is carried is shown so, whatever was started there.
        for (place, showID) in DemoPlace.plays(from: carried ?? "") {
            model.showAsCarried(showID: showID, in: place.groupID)
        }
        if refused {
            model.showCarryOnRefused()
        }
    }

    /// What `-sound` named.
    static let soundTone = "tone"
    static let noSound = "none"
    static let soundOff = "off"
    static let soundOn = "on"

    /// Gives a show a sound as if the file had been picked, or takes it away.
    @MainActor
    private static func give(_ sound: String, to config: ShowConfig, in model: AppModel) async {
        switch sound {
        case noSound:
            model.removeSound(for: config.id)
        case soundOff, soundOn:
            model.setSoundOn(sound == soundOn, for: config.id)
        case soundTone:
            // Made here, so that no file has to be reachable from inside the app's sandbox.
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Test tone.wav")
            guard (try? SoundLibrary.testTone().write(to: file)) != nil else { return }
            _ = await model.setSound(from: file, for: config.id)
            try? FileManager.default.removeItem(at: file)
        default:
            _ = await model.setSound(from: URL(fileURLWithPath: sound), for: config.id)
        }
    }
    #endif
}

#endif
