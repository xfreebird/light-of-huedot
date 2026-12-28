import SwiftUI

/// The app with a keyboard alone (spec/keyboard.md): the commands that have a shortcut, when each can be
/// used, and where the arrow keys lead in a grid of tiles.
///
/// The shortcuts are the contract's: Command-, for Settings, Command-N for a new show, Command-Return to
/// play the show on screen or stop it if it plays here, Command-. to stop every show. Command-F is left
/// out: no screen has a search field. Command-[ goes back, as it does in the system's own apps.
enum KeyCommand: CaseIterable {
    case settings
    case newShow
    case importShow
    case playOrStop
    case stopAll
    case back
}

@MainActor
extension AppModel {
    /// The screen on top: nil for the home screen.
    private var topRoute: Route? { path.last }

    /// The show whose screen is on top, if one is.
    private var showOnScreen: ShowConfig? {
        guard case .show(let id)? = topRoute else { return nil }
        return show(id: id)
    }

    /// Whether the show on screen plays in the current place: then the command stops it there.
    var stopsShowOnScreen: Bool {
        guard let config = showOnScreen else { return false }
        return activeShowID == config.id
    }

    /// Whether a command can be used now. One that cannot is greyed in the Mac's menus and does nothing.
    func canPerform(_ command: KeyCommand) -> Bool {
        guard phase == .ready, !needsPairing else { return false }
        switch command {
        case .settings:
            return topRoute != .settings && !isEditing
        case .newShow:
            return !isEditing
        case .importShow:
            return linkEntry == nil
        case .playOrStop:
            guard showOnScreen != nil else { return false }
            return stopsShowOnScreen || !targetLights.isEmpty
        case .stopAll:
            return isPlaying
        case .back:
            // The editor asks before it throws changes away, with its own Cancel; nothing goes round that.
            return !path.isEmpty && !isEditing
        }
    }

    /// True while the editor is on top: its changes are not left behind by a shortcut.
    private var isEditing: Bool {
        if case .editor? = topRoute { return true }
        return false
    }

    /// Does what a command says, if it can be used now.
    func perform(_ command: KeyCommand) {
        guard canPerform(command) else { return }
        switch command {
        case .settings:
            path.append(.settings)
        case .newShow:
            path.append(.editor(nil))
        case .importShow:
            linkEntry = .paste
        case .playOrStop:
            guard let config = showOnScreen else { return }
            if stopsShowOnScreen {
                if let place = selectedGroup {
                    stop(placeID: place.id)
                }
            } else {
                Task { await start(config) }
            }
        case .stopAll:
            stopAll()
        case .back:
            path.removeLast()
        }
    }
}

/// The commands in the Mac's menus, each with its shortcut, so that they are found. On an iPad with a
/// keyboard the same commands are in the list that holding Command shows, and in its menu bar; on an
/// iPhone with a keyboard the shortcuts work without being shown anywhere.
struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        // One bridge, and one place the screens act on: there is nothing a second window could add. What
        // the File menu does have is a new show, and the way in for a show someone shared.
        CommandGroup(replacing: .newItem) {
            Button(L10n.keysNewShow) {
                model.perform(.newShow)
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(!model.canPerform(.newShow))
            Button(L10n.importAction) {
                model.perform(.importShow)
            }
            .disabled(!model.canPerform(.importShow))
        }
        CommandGroup(replacing: .appSettings) {
            Button(L10n.macMenuSettings) {
                model.perform(.settings)
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(!model.canPerform(.settings))
        }
        CommandGroup(before: .toolbar) {
            Button(L10n.keysBack) {
                model.perform(.back)
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!model.canPerform(.back))
        }
        CommandMenu(L10n.macMenuShow) {
            Button(model.stopsShowOnScreen ? L10n.keysStopThis : L10n.keysPlayThis) {
                model.perform(.playOrStop)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!model.canPerform(.playOrStop))
            // Stops everything that plays: one show, or with several places all of them.
            Button(model.sessions.count > 1 ? L10n.macMenuStopAll : L10n.macMenuStop) {
                model.perform(.stopAll)
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!model.canPerform(.stopAll))
        }
    }
}

/// Where the arrow keys lead in a grid that is filled row by row.
enum GridKeys {
    enum Direction {
        case left, right, up, down
    }

    /// How many tiles stand side by side in a grid of this width: as many as fit, as the grid itself
    /// decides it.
    static func columns(in width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        max(Int((width + spacing) / (minimum + spacing)), 1)
    }

    /// The tile an arrow key leads to from the tile at `index`, or nil where the grid ends in that
    /// direction: the focus then stays, and is not carried round to the other side.
    static func index(from index: Int, _ direction: Direction, count: Int, columns: Int) -> Int? {
        guard count > 0, columns > 0, (0..<count).contains(index) else { return nil }
        switch direction {
        case .left:
            return index % columns > 0 ? index - 1 : nil
        case .right:
            return index % columns < columns - 1 && index + 1 < count ? index + 1 : nil
        case .up:
            return index >= columns ? index - columns : nil
        case .down:
            if index + columns < count { return index + columns }
            // Under a tile of the row before the last there may be none: then the last tile, if it is
            // in a row further down.
            return (count - 1) / columns > index / columns ? count - 1 : nil
        }
    }
}

#if os(macOS)
enum KeyboardNavigation {
    /// On a Mac, Tab stops at buttons, switches and sliders only with "Keyboard navigation" on in System
    /// Settings, and it is off until someone turns it on. This app is to be usable with a keyboard
    /// alone, so within the app it counts as on unless the person has chosen otherwise: the value is
    /// registered as a default, which a choice made in System Settings comes before.
    static func turnOnByDefault(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [key: 2])
    }

    static let key = "AppleKeyboardUIMode"
}
#endif
