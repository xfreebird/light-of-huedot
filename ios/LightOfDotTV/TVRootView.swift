import SwiftUI

/// The Apple TV app's screens: connecting, then the shows.
struct TVRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .launching:
                ZStack {
                    Theme.background.ignoresSafeArea()
                    BrandDot(size: 44, pulsing: true)
                }
            case .onboarding:
                NavigationStack {
                    TVConnectView()
                }
            case .ready:
                NavigationStack(path: $model.path) {
                    TVHomeView()
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .show(let id):
                                TVShowRoute(id: id)
                            case .settings:
                                TVSettingsView()
                            case .addBridge:
                                TVConnectView(isAdding: true)
                            case .pair(let bridge):
                                TVPairView(bridge: bridge)
                            case .editor, .assistant:
                                // Neither exists on an Apple TV, and nothing here leads to them.
                                Theme.background.ignoresSafeArea()
                            }
                        }
                }
            }
        }
        // The icon's scene coming together, once, when the app starts (spec/intro.md).
        .modifier(IntroGate(ready: model.phase != .launching, interrupted: false))
        .tint(Theme.accent)
        // For the first frame; the windows themselves are set right after (see Platform.apply).
        .preferredColorScheme(model.appearance.colorScheme)
        .onAppear { Platform.apply(model.appearance) }
        .task {
            await model.bootstrap()
            #if DEBUG
            await TVLaunch.apply(to: model)
            #endif
        }
        .onAppear {
            // The app starts off screen as far as the model knows (see LightOfDotTVApp).
            if scenePhase != .background {
                model.setForeground(true)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // tvOS suspends the app when it leaves the screen: the Hue Bridge carries the shows on, and
            // the app takes them over when it is back (spec/on-the-bridge.md).
            switch phase {
            case .active:
                model.setForeground(true)
                // What the other devices did while this one was away.
                model.syncShows()
            case .background: model.setForeground(false)
            default: break
            }
        }
    }
}

/// Looks a show up when its screen is drawn, so a show that changed in the meantime appears as it is now.
private struct TVShowRoute: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        if let config = model.show(id: id) {
            TVShowView(config: config)
        } else {
            Theme.background.ignoresSafeArea()
        }
    }
}

/// The shows an Apple TV offers. It has no microphone, so the show that follows sound is left out.
enum TVShows {
    static var builtIn: [ShowConfig] {
        ShowCatalog.all.filter { $0.pattern != .sound }
    }
}

/// Speed and brightness are set in steps with the remote, where the other apps have sliders.
enum TVSteps {
    static let speed = 0.25
    static let brightness = 0.1

    /// The next value on the grid of `step`, up or down, kept inside `range`. A value between two grid
    /// lines (one set on another device, say) moves to the nearest line in that direction.
    static func next(after value: Double, step: Double, in range: ClosedRange<Double>, up: Bool) -> Double {
        let position = value / step
        let nearest = position.rounded()
        let onGrid = abs(position - nearest) < 0.001
        let target = up
            ? (onGrid ? nearest + 1 : position.rounded(.up))
            : (onGrid ? nearest - 1 : position.rounded(.down))
        return min(max(target * step, range.lowerBound), range.upperBound)
    }

    static func canMove(_ value: Double, in range: ClosedRange<Double>, up: Bool) -> Bool {
        up ? value < range.upperBound - 0.001 : value > range.lowerBound + 0.001
    }
}
