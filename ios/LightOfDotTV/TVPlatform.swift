import SwiftUI
import UIKit

// What the code shared with the iOS and the Mac app expects from a platform, as an Apple TV does it.
// The iOS and Mac forms are in LightOfDot/App/Platform.swift and LightOfDot/UI/RootView.swift, which
// are not part of this app: when the shared code starts to use something new from there, it needs its
// Apple TV form here.

/// The few things an Apple TV does differently from an iPhone and a Mac, apart from how the screens look.
@MainActor
enum Platform {
    /// tvOS suspends an app that leaves the screen, as iOS does. Only a sound that is heard keeps it, and
    /// its shows, running there.
    static let playsInBackground = false

    /// Call when a show starts or ends. An Apple TV left alone starts its screen saver and then sleeps,
    /// which would end the show, so it stays awake for as long as one plays, whatever `keepAwake` says:
    /// nobody holds a television in their hand to keep it on.
    static func showIsPlaying(_ playing: Bool, keepAwake: Bool) {
        UIApplication.shared.isIdleTimerDisabled = playing
    }

    /// Makes everything the app shows light or dark, or hands the choice back to the Apple TV.
    static func apply(_ appearance: Appearance) {
        let style: UIUserInterfaceStyle = switch appearance {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

/// Where the home screen can lead. The model keeps the open screens as a list of these. An Apple TV has
/// no editor and no assistant; the two cases are here because the shared model is written for all apps.
enum Route: Hashable {
    case show(String)
    case settings
    case editor(String?)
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

/// What is said about lights and dots: demo mode has dots on the screen, a bridge has lights.
func lightCount(_ count: Int, demo: Bool) -> String {
    demo ? L10n.countDots(count) : L10n.countLights(count)
}

extension View {
    /// The buttons of a screen as Liquid Glass, which tvOS 26 brought: the bar at the top of the home
    /// screen, and what a show's screen is steered with. Before that they are as tvOS drew them.
    @ViewBuilder
    func glassButtons() -> some View {
        if #available(tvOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            self
        }
    }

    /// The main button of a screen: glass in the tint from tvOS 26.
    @ViewBuilder
    func mainGlassButton() -> some View {
        if #available(tvOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            self
        }
    }
}
