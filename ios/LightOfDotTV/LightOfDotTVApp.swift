import SwiftUI

/// Light of Huedot on Apple TV. It plays the shows; it makes and changes none.
@main
struct LightOfDotTVApp: App {
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        Self.startShowSync(for: model)
    }

    var body: some Scene {
        WindowGroup {
            TVRootView()
                .environment(model)
        }
    }

    // ICLOUD (read-only) ---------------------------------------------------------------------------------
    // The shows a person made on their other devices arrive through iCloud's key-value store
    // (spec/show-link.md, section 6). This is the one place where the object that reads that store is
    // started on Apple TV. It must be started read-only: this app never writes a show or a deletion.
    // What it merges goes into `Storage.customShows`, which is what the screens here list.
    private static func startShowSync(for model: AppModel) {
        // Nothing yet: the sync object belongs to the iOS app's sharing and iCloud work.
    }
}
