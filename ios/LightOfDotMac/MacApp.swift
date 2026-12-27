#if os(macOS)
import AppKit
import SwiftUI

/// What only the Mac app needs from the system: a say in when the app quits.
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// Set once, when the app starts.
    static weak var model: AppModel?

    /// A show plays on without a window; the menu bar item is then the way to it. With nothing playing,
    /// closing the window quits, as it does in other one-window apps.
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Before the first window is drawn, so it does not open in the other appearance.
        if let model = Self.model {
            Platform.apply(model.appearance)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Self.model?.activeShowID == nil
    }

    /// Quitting in the middle of a show stops it first and waits until the lights have been put back.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model, model.activeShowID != nil else { return .terminateNow }
        Task { @MainActor in
            _ = await model.stopAndSettle()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// The Mac's counterpart of the Live Activity: an item in the menu bar for as long as a show plays, with
/// what is playing, where, and a way to stop it without bringing the window forward.
struct NowPlayingMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let status = model.playback {
            Text(status.showName)
            Text(NowPlayingMenu.place(of: status))
            Divider()
            Button(L10n.macMenuStop) {
                model.stopShow()
            }
            Divider()
        }
        Button(L10n.macMenuOpen) {
            MainWindow.bringForward(orOpenWith: openWindow)
        }
    }

    /// "Office · 3 lights", or that the show plays on screen only.
    static func place(of status: PlaybackStatus) -> String {
        guard let place = status.place else { return L10n.livePlayingOnScreen }
        return L10n.commonTwoParts(first: place, second: L10n.countLights(status.lightCount))
    }
}

/// The app has one window. It can be closed while a show plays and is opened again from the menu bar item
/// or the Dock.
@MainActor
enum MainWindow {
    static let id = "main"

    static func bringForward(orOpenWith openWindow: OpenWindowAction) {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id) == true && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: id)
        }
    }
}

/// The menus a Mac app is expected to have: Settings under the app's name, and the show's commands.
struct MacCommands: Commands {
    let model: AppModel

    var body: some Commands {
        // One bridge and one show at a time: there is nothing a second window could add. What the File menu
        // does have is the way in for a show someone shared.
        CommandGroup(replacing: .newItem) {
            Button(L10n.importAction) {
                model.linkEntry = .paste
            }
            .disabled(model.phase != .ready || model.linkEntry != nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button(L10n.macMenuSettings) {
                guard model.phase == .ready else { return }
                model.path = [.settings]
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        CommandMenu(L10n.macMenuShow) {
            Button(L10n.macMenuStop) {
                model.stopShow()
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(model.activeShowID == nil)
        }
    }
}
#endif
