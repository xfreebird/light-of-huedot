import Foundation

/// What the app's state asks of the desktop. The windows say how it is done (see the app's `main.swift`), so
/// this part of the app needs no GTK and runs in tests as it is.
@MainActor
enum Platform {
    /// A show goes on while the window is behind others, as on a Mac.
    static let playsInBackground = true

    /// Makes everything the app shows light or dark, or hands the choice back to the desktop.
    static var applyAppearance: (Appearance) -> Void = { _ in }

    /// Called when a show starts or ends and when the setting changes: whether one plays, and whether the
    /// screen is to stay on meanwhile.
    static var playingChanged: (_ playing: Bool, _ keepAwake: Bool) -> Void = { _, _ in }

    static func showIsPlaying(_ playing: Bool, keepAwake: Bool) {
        playingChanged(playing, keepAwake)
    }

    static func apply(_ appearance: Appearance) {
        applyAppearance(appearance)
    }
}
