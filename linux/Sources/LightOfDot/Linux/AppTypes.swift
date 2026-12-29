import Foundation

// The few types the shared code names that the iOS app declares beside its SwiftUI screens, which Linux
// does not build. They say the same here.

/// Where a click on the home screen can lead. As in `ios/LightOfDot/UI/RootView.swift`.
enum Route: Hashable {
    case show(String)
    case settings
    /// The editor, for the custom show with this id or, with nil, for a new one.
    case editor(String?)
    /// Asking an assistant for a show in plain words. The Linux app has none; the shared code names it.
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

/// Where a shape gets its colour: from the show's own palette (the index wraps around), or a fixed `0xRRGGBB`.
/// The second value is the opacity. As in `ios/LightOfDot/UI/Illustrations.swift`.
enum Ink: Equatable, Sendable {
    case palette(Int, Double = 1)
    case fixed(UInt32, Double = 1)
}

/// One filled or stroked outline of an illustration, drawn on a 120 × 80 canvas, and how it moves if it does.
/// The outlines themselves are in the shared `IllustrationData.swift`.
struct IllustrationShape: Equatable, Sendable {
    let path: String
    let fill: Ink?
    let stroke: Ink?
    let width: Double
    let motion: Motion?

    init(_ path: String, fill: Ink? = nil, stroke: Ink? = nil, width: Double = 0, motion: Motion? = nil) {
        self.path = path
        self.fill = fill
        self.stroke = stroke
        self.width = width
        self.motion = motion
    }
}

/// The shared code asks whether the device is signed in to iCloud. There is no iCloud here: shows stay on
/// this computer and move to another one as a link.
enum ICloudShowStore {
    static var isAccountAvailable: Bool { false }
}
