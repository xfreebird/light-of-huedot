import SwiftUI

/// Light of Huedot on Apple Watch: a remote for the show the iPhone app plays.
///
/// A show runs on the iPhone only while its app is on screen, and a watch app is suspended minutes after
/// the wrist goes down, so the watch does not talk to the bridge. It asks the iPhone app, and shows what
/// the iPhone app says.
@main
struct LightOfDotWatchApp: App {
    @State private var remote = WatchRemote(link: WatchLaunch.link())

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(remote)
                .tint(WatchColors.accent)
        }
    }
}

/// How the app was asked to start. `-demo YES` gives it an iPhone that is not there, in debug builds only:
/// for the store's pictures and for tests.
///
///     -demo YES -screen list|playing|places
///
/// `playing` opens on a show that plays; `places` on the list, with a show playing in each of two places.
enum WatchLaunch {
    @MainActor
    static func link() -> WatchPhoneLink {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demo") {
            let screen = UserDefaults.standard.string(forKey: "screen")
            return WatchDemoPhone(playing: screen == "playing", places: screen == "places")
        }
        #endif
        return WatchPhone()
    }
}

enum WatchColors {
    /// The app's accent, as in the other apps' dark appearance. A watch is always dark.
    static let accent = Color(red: 0x8C / 255, green: 0x9E / 255, blue: 1)

    static func color(_ hex: Int) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
