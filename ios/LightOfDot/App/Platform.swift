import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The few things an iPhone and a Mac do differently, apart from how the screens look.
@MainActor
enum Platform {
    /// Whether a show goes on while the app is not in front. iOS suspends an app that leaves the screen, so
    /// a show pauses there. A Mac lets it run behind other windows and with its window closed.
    #if os(macOS)
    static let playsInBackground = true
    #else
    static let playsInBackground = false
    #endif

    #if os(macOS)
    private static var activity: NSObjectProtocol?
    #endif

    /// Call when a show starts or ends and when the setting changes.
    ///
    /// iOS: the screen stays on while a show plays, if the person wants that.
    /// macOS: while a show plays the system must not slow the app down behind other windows (App Nap would
    /// stall the show). With the setting on, the Mac and its display stay awake too; with it off the Mac
    /// may go to sleep when idle, and the show carries on when it wakes.
    static func showIsPlaying(_ playing: Bool, keepAwake: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = playing && keepAwake
        #else
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        guard playing else { return }
        let options: ProcessInfo.ActivityOptions = keepAwake
            ? [.userInitiated, .idleDisplaySleepDisabled]
            : .userInitiatedAllowingIdleSystemSleep
        activity = ProcessInfo.processInfo.beginActivity(options: options, reason: "A light show is playing")
        #endif
    }

    /// Makes everything the app shows light or dark, or hands the choice back to the device.
    ///
    /// iOS: set on the windows, so sheets, alerts and the keyboard follow too. A SwiftUI preference on the
    /// root view alone leaves those behind.
    /// macOS: set on the app, so the title bar, the menus and the menu bar item's menu follow.
    static func apply(_ appearance: Appearance) {
        #if os(iOS)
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
        #else
        NSApp?.appearance = switch appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        #endif
    }

    /// Opens the place where the microphone can be allowed after it was refused.
    static func openMicrophoneSettings() {
        #if os(iOS)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
        #else
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else { return }
        NSWorkspace.shared.open(url)
        #endif
    }
}

extension View {
    /// On iOS a pushed screen has its title small, in the bar. A Mac window has only one kind of title.
    func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// For a screen that draws its own heading on iOS. On a Mac the window's title bar stays.
    func withoutNavigationBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    /// A field for an IP address: digits and dots, taken as they are typed.
    func addressEntry() -> some View {
        #if os(iOS)
        keyboardType(.numbersAndPunctuation)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }

    /// A field for a name: the on-screen keyboard starts each sentence with a capital.
    func nameEntry() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.sentences)
        #else
        self
        #endif
    }
}
