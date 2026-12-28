import SwiftUI

/// Light of Huedot on Apple TV. It plays the shows, with the sounds they were given on the person's other
/// devices; it makes and changes none.
@main
struct LightOfDotTVApp: App {
    @State private var model: AppModel

    init() {
        let store = ICloudShowStore()
        let cloud = AppCloud.forApp(beside: store)
        let model = TVCloud.model(reading: cloud.store, sounds: cloud.library, soundCloud: cloud.sounds)
        model.soundOutput = ShowSoundPlayer.shared
        // tvOS suspends the app soon after it leaves the screen: handing the shows over to the Hue
        // Bridge is given the time it takes.
        model.beginsOffScreen()
        model.finishing = { BackgroundTime.run($0) }
        // Whenever iCloud says another device wrote something, the shows and their sounds are brought up to date.
        store.start { [weak model] in model?.syncShows() }
        _model = State(initialValue: model)
    }

    var body: some Scene {
        WindowGroup {
            TVRootView()
                .environment(model)
        }
    }
}

/// The shows a person made on their iPhone, iPad or Mac, on Apple TV.
///
/// They arrive through iCloud's key-value store (spec/show-link.md, section 6) and are listed under
/// "Your shows". This app only reads that store: it has no editor, takes no links, and never writes a show
/// or a deletion. This is the one place where the model of the Apple TV app is made, so that rule is kept
/// in one line.
///
/// The sounds of shows arrive the same way (spec/show-sound.md, section 4): the store says which shows
/// have one, and the files are fetched from the person's private iCloud database. An Apple TV has no way
/// to pick a file, so it gives a show no sound, changes none and removes none; it plays what arrived.
@MainActor
enum TVCloud {
    /// The app's model, reading the person's shows from `cloud` and never writing there. What arrived is
    /// kept on the Apple TV (`Storage.customShows` and `Storage.showLedger`), so the shows are there at the
    /// next launch before iCloud has answered, and a deletion that arrives later still takes its show away.
    ///
    /// `sounds` is where the fetched audio files are kept, and `soundCloud` where they are fetched from;
    /// without either the Apple TV has no sounds.
    static func model(
        reading cloud: CloudStore, storage: Storage = Storage(), now: @escaping () -> Date = Date.init,
        sounds: SoundLibrary? = nil, soundCloud: (any SoundCloud)? = nil
    ) -> AppModel {
        let model = AppModel(storage: storage, cloud: cloud, cloudWrites: false, now: now, sounds: sounds, soundCloud: soundCloud)
        // tvOS stops an app's sound when the app leaves the screen. The show is the Hue Bridge's from then on.
        model.soundPausesOffScreen = true
        return model
    }

    /// What stands under "Your shows" while there are none.
    static func emptyHint(signedIn: Bool) -> String {
        signedIn ? L10n.tvHomeOwnShowsHint : L10n.tvHomeSignInHint
    }
}
