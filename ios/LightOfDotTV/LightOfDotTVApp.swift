import SwiftUI

/// Light of Huedot on Apple TV. It plays the shows; it makes and changes none.
@main
struct LightOfDotTVApp: App {
    @State private var model: AppModel

    init() {
        let cloud = ICloudShowStore()
        let model = TVCloud.model(reading: cloud)
        // Whenever iCloud says another device wrote something, the list is brought up to date.
        cloud.start { [weak model] in model?.syncShows() }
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
@MainActor
enum TVCloud {
    /// The app's model, reading the person's shows from `cloud` and never writing there. What arrived is
    /// kept on the Apple TV (`Storage.customShows` and `Storage.showLedger`), so the shows are there at the
    /// next launch before iCloud has answered, and a deletion that arrives later still takes its show away.
    static func model(reading cloud: CloudStore, storage: Storage = Storage(), now: @escaping () -> Date = Date.init) -> AppModel {
        AppModel(storage: storage, cloud: cloud, cloudWrites: false, now: now)
    }

    /// What stands under "Your shows" while there are none.
    static func emptyHint(signedIn: Bool) -> String {
        signedIn ? L10n.tvHomeOwnShowsHint : L10n.tvHomeSignInHint
    }
}
