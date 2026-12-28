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
        watchSleep()
    }

    /// A Mac that goes to sleep takes the app with it: the shows are handed over to the Hue Bridge
    /// first, and taken over again when the Mac wakes (spec/on-the-bridge.md, section 4). The system
    /// waits with sleeping until everyone who listens for this has returned, for half a minute at most;
    /// the app keeps it waiting for as long as the hand-over takes, and never longer than quitting waits.
    private func watchSleep() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard let model = Self.model, model.isPlaying else { return }
                let bound = AppModel.quitBound(places: model.sessions.count)
                model.setAsleep(true)
                var settled = false
                Task { @MainActor in
                    await model.bridgeSettled(within: bound)
                    settled = true
                }
                // The requests run on this thread's run loop, which is kept turning meanwhile.
                let deadline = Date().addingTimeInterval(bound + 0.5)
                while !settled, Date() < deadline {
                    RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
                }
            }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                Self.model?.setAsleep(false)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Self.model?.isPlaying != true
    }

    /// Quitting in the middle of a show waits until the Hue Bridge has taken the shows it can carry on,
    /// and until every other show is stopped and its lights are put back (`AppModel.quit`).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model, model.isPlaying else { return .terminateNow }
        Task { @MainActor in
            await model.quit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// The Mac's counterpart of the Live Activity: an item in the menu bar for as long as a show plays, with
/// what is playing, where, and a way to stop it without bringing the window forward. With shows in
/// several places it lists them in the order they were started, each with its own Stop command, and has
/// one that stops them all (spec/rooms.md, section 4).
struct NowPlayingMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let playback = model.playback
        if playback.count == 1, let status = playback.first {
            Text(status.showName)
            Text(NowPlayingMenu.place(of: status))
            Divider()
            Button(L10n.macMenuStop) {
                model.stop(placeID: status.placeID)
            }
            Divider()
        } else if !playback.isEmpty {
            ForEach(playback) { status in
                Text(L10n.commonTwoParts(first: status.showName, second: status.place))
                Button(L10n.macMenuStopIn(status.place)) {
                    model.stop(placeID: status.placeID)
                }
                Divider()
            }
            Button(L10n.macMenuStopAll) {
                model.stopAll()
            }
            Divider()
        }
        Button(L10n.macMenuOpen) {
            MainWindow.bringForward(orOpenWith: openWindow)
        }
    }

    /// "Office · 3 lights", or that the show plays on screen only.
    static func place(of status: PlaybackStatus) -> String {
        guard !status.isOnScreenOnly else { return L10n.livePlayingOnScreen }
        return L10n.commonTwoParts(first: status.place, second: L10n.countLights(status.lightCount))
    }

    /// What is read aloud for the item in the menu bar: the show that plays, or how many places play.
    static func label(for playback: [PlaybackStatus]) -> String {
        guard playback.count > 1 else {
            return L10n.macMenuPlaying(playback.first?.showName ?? L10n.appName)
        }
        return L10n.playingInPlaces(playback.count)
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
        // One bridge, and one place the screens act on: there is nothing a second window could add. What
        // the File menu does have is the way in for a show someone shared.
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
            // Stops everything that plays: one show, or with several places all of them.
            Button(model.sessions.count > 1 ? L10n.macMenuStopAll : L10n.macMenuStop) {
                model.stopAll()
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!model.isPlaying)
        }
    }
}
#endif
