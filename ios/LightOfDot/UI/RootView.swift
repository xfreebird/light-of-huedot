import SwiftUI

/// Where a tap on the home screen can lead.
enum Route: Hashable {
    case show(String)
    case settings
    /// The editor, for the custom show with this id or, with nil, for a new one.
    case editor(String?)
    /// Asking the assistant on the device for a show in plain words.
    case assistant
    /// The search for one more bridge, from Settings.
    case addBridge
    /// Pairing with a bridge while the app has others.
    case pair(DiscoveredBridge)

    /// Whether this is one of the screens a bridge is paired on.
    var isAboutPairing: Bool {
        switch self {
        case .addBridge, .pair: true
        default: false
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .launching:
                LaunchView()
            case .onboarding:
                NavigationStack {
                    ConnectView()
                }
            case .ready:
                NavigationStack(path: $model.path) {
                    HomeView()
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .show(let id):
                                ShowRoute(id: id)
                            case .settings:
                                SettingsView()
                            case .editor(let id):
                                EditorView(showID: id)
                            case .assistant:
                                AssistantView()
                            case .addBridge:
                                ConnectView(isAdding: true)
                            case .pair(let bridge):
                                PairView(bridge: bridge)
                            }
                        }
                }
            }
        }
        // The icon's scene coming together, once, when the app starts (spec/intro.md). A link that comes
        // in is not kept waiting behind it.
        .modifier(IntroGate(ready: model.phase != .launching, interrupted: model.linkEntry != nil || model.linkNotice != nil))
        // With a keyboard alone (spec/keyboard.md): the buttons and switches of every screen take the focus.
        .keyReach()
        .tint(Theme.accent)
        #if os(iOS) || os(visionOS)
        // For the first frame; the windows themselves are set right after (see Platform.apply).
        .preferredColorScheme(model.appearance.colorScheme)
        .onAppear { Platform.apply(model.appearance) }
        #endif
        .task {
            await model.bootstrap()
            // Does something only when the app was started for its pictures (see PictureArguments).
            await PictureArguments.apply(to: model)
        }
        .onOpenURL { url in
            // A tap on the Live Activity (iOS), or a link from elsewhere: it opens a show or offers to add
            // one, it never starts one.
            if let id = DeepLink.showID(from: url) {
                Task { _ = await model.reveal(showID: id, placeID: DeepLink.placeID(from: url)) }
            } else if let link = DeepLink.sharedShowLink(from: url) {
                // The link as it is written: a community show's sound is named after the token.
                Task { await model.receive(link: link) }
            }
        }
        .sheet(item: $model.linkEntry, onDismiss: { model.linkSheetClosed() }) { entry in
            ImportShowView(entry: entry)
                .keyReach()
                .environment(model)
                .tint(Theme.accent)
        }
        .alert(
            model.linkNotice ?? "",
            isPresented: Binding(get: { model.linkNotice != nil }, set: { if !$0 { model.linkNotice = nil } })
        ) {}
        .onAppear {
            // The app starts off screen as far as the model knows (see LightOfDotApp): the system may
            // have started it for Siri or the watch. With a window that is to be seen, it is on screen.
            if !Platform.playsInBackground, scenePhase != .background {
                model.setForeground(true)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back in front: what the person's other devices did to the shows in the meantime is taken in.
            if phase == .active {
                model.syncShows()
            }
            // A Mac does not suspend an app behind other windows, so the app plays on there. Elsewhere
            // the Hue Bridge carries the shows on while the app is away (spec/on-the-bridge.md).
            guard !Platform.playsInBackground else { return }
            switch phase {
            case .active: model.setForeground(true)
            case .background: model.setForeground(false)
            default: break
            }
        }
        #if os(macOS)
        // A link opens in the window that is there; without this a Mac would make a second one for it.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        #endif
    }
}

/// Looks a show up when the screen is drawn, so a show edited in the meantime appears as it is now.
private struct ShowRoute: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        if let config = model.show(id: id) {
            ShowView(config: config)
        } else {
            Theme.background.ignoresSafeArea()
        }
    }
}

private struct LaunchView: View {
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            BrandDot(size: 28, pulsing: true)
        }
    }
}
