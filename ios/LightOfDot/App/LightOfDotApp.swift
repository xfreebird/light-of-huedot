import SwiftUI

@main
struct LightOfDotApp: App {
    @State private var model: AppModel
    #if os(iOS)
    /// Kept for as long as the app runs; it holds the Live Activity of the show that is playing.
    private let liveActivity: ShowActivityController
    /// The same for the home screen widgets.
    private let widgets: WidgetDesk
    #else
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    #endif

    init() {
        let store = ICloudShowStore()
        let cloud = AppCloud.forApp(beside: store)
        let model = AppModel(
            // What the Hue Bridge carries on is remembered in a file no backup takes along.
            storage: Storage(handOvers: HandOverFile.standard),
            cloud: cloud.store, cloudAccount: cloud.hasAccount, sounds: cloud.library, soundCloud: cloud.sounds
        )
        ShowSoundPlayer.shared.shownShow = { [weak model] in model?.soundingShowID.flatMap { model?.show(id: $0) } }
        model.soundOutput = ShowSoundPlayer.shared
        model.soundFetcher = WebSoundFetcher()
        store.start { [weak model] in model?.syncShows() }
        _model = State(initialValue: model)
        SiriSupport.connect(model)
        #if os(iOS)
        // iOS may start the app without showing it, for Siri, a widget's button or the watch, and
        // suspends it soon after it leaves the screen.
        model.beginsOffScreen()
        model.finishing = { BackgroundTime.run($0) }
        liveActivity = ShowActivityController.connect(model)
        widgets = WidgetDesk.connect(model)
        // The Apple Watch app is a remote for this one (Watch/WatchLink.swift).
        WatchLink.connect(model)
        #else
        MacAppDelegate.model = model
        #endif
    }

    var body: some Scene {
        #if os(iOS)
        WindowGroup {
            RootView()
                .environment(model)
        }
        // With a keyboard on an iPad or an iPhone: the same shortcuts as on a Mac.
        .commands {
            AppCommands(model: model)
        }
        #else
        WindowGroup(id: MainWindow.id) {
            RootView()
                .environment(model)
                .frame(minWidth: 420, minHeight: 600)
        }
        .defaultSize(width: 1080, height: 780)
        .commands {
            AppCommands(model: model)
        }

        // There for as long as a show plays, as the Live Activity is on an iPhone.
        MenuBarExtra(isInserted: Binding(get: { model.isPlaying }, set: { _ in })) {
            NowPlayingMenu()
                .environment(model)
        } label: {
            Image(systemName: "lightbulb.led.fill")
                .accessibilityLabel(NowPlayingMenu.label(for: model.playback))
        }
        #endif
    }
}
