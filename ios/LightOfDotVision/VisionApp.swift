import SwiftUI

/// The app on Apple Vision Pro: one window with the screens of the iPad app, drawn on the window's glass
/// (see `Theme`). It has no Live Activity and no widget, as visionOS has neither; everything else is the
/// code the iOS app is built from.
@main
struct LightOfDotVisionApp: App {
    @State private var model: AppModel

    init() {
        let store = ICloudShowStore()
        let cloud = AppCloud.forApp(beside: store)
        let model = AppModel(
            // What the Hue Bridge carries on is remembered in a file no backup takes along.
            storage: Storage(handOvers: HandOverFile.standard),
            cloud: cloud.store, cloudAccount: cloud.hasAccount, sounds: cloud.library, soundCloud: cloud.sounds
        )
        // visionOS may start the app without a window, for Siri, and suspends it when its window is closed.
        model.beginsOffScreen()
        model.finishing = { BackgroundTime.run($0) }
        ShowSoundPlayer.shared.shownShow = { [weak model] in model?.soundingShowID.flatMap { model?.show(id: $0) } }
        model.soundOutput = ShowSoundPlayer.shared
        model.soundFetcher = WebSoundFetcher()
        store.start { [weak model] in model?.syncShows() }
        _model = State(initialValue: model)
        SiriSupport.connect(model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .frame(minWidth: VisionWindow.minimum.width, minHeight: VisionWindow.minimum.height)
        }
        .defaultSize(VisionWindow.initial)
        // The window can be made any size from the smallest the screens fit in, as an iPad window can:
        // wide, it has the two panes of the iPad app; narrow, the single column of the iPhone app.
        .windowResizability(.contentMinSize)
    }
}

enum VisionWindow {
    /// Wide enough for two panes side by side, and tall enough for the built-in shows on the home screen
    /// and for everything the editor has, without scrolling.
    static let initial = CGSize(width: 1280, height: 940)
    static let minimum = CGSize(width: 480, height: 600)
}
