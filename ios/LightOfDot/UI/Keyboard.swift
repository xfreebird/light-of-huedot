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
    case assistant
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
        // Under a sheet nothing moves: the sheet is closed first. Stopping every show is always at hand.
        if command != .stopAll, showsPlaces || linkEntry != nil { return false }
        switch command {
        case .settings:
            return topRoute != .settings && !isEditing
        case .newShow:
            return !isEditing
        case .assistant:
            return ShowAssistantSupport.availability != .unsupported && topRoute != .assistant && !isEditing
        case .importShow:
            return true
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
        case .assistant:
            path.append(.assistant)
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
        // There is one current place the screens act on: there is nothing a second window could add. What
        // the File menu does have is a new show, and the way in for a show someone shared.
        CommandGroup(replacing: .newItem) {
            Button(L10n.keysNewShow) {
                model.perform(.newShow)
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(!model.canPerform(.newShow))
            if ShowAssistantSupport.availability != .unsupported {
                Button(L10n.assistantTitle) {
                    model.perform(.assistant)
                }
                .disabled(!model.canPerform(.assistant))
            }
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

// MARK: - Controls that take the focus in their own right

/// A Mac lets Tab stop at buttons, switches and sliders only with "Keyboard navigation" on in System
/// Settings, which is off until someone turns it on. The app is to be usable with a keyboard as it comes,
/// so on a Mac its controls take the focus themselves: Tab stops at them, Return or Space presses, and the
/// system draws its focus ring around them.
///
/// iOS gives the focus of a keyboard to text fields and, without Full Keyboard Access, to nothing else,
/// on an iPad as on an iPhone. There the lists that matter keep a mark of their own (see `MarkKeys`), the
/// shortcuts work, and everything else is reached with the system's Full Keyboard Access.
#if os(macOS)
/// The focus for a button, laid around it as a style of its own; the look the button has comes from the
/// style named after it: `.pressStyle(.plain)` in place of `.buttonStyle(.plain)`. A button that names
/// no style has the focus from `keyReach()` on its screen.
struct KeyReachButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Reach(configuration: configuration)
    }

    private struct Reach: View {
        let configuration: PrimitiveButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            // The button inside gives up the focus it would take with the system's setting on, so that
            // Tab stops once at it whatever the setting says.
            Button(configuration)
                .focusable(false)
                .focusable(isEnabled)
                .onKeyPress(keys: [.return, .space]) { _ in
                    configuration.trigger()
                    return .handled
                }
        }
    }
}

private struct KeyReachToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .focusable(false)
            .focusable()
            .onKeyPress(keys: [.space]) { _ in
                configuration.isOn.toggle()
                return .handled
            }
    }
}

/// One of a row or a list of things that take the focus: the arrow keys along it lead to the one before
/// and the one after, and stop at its ends.
private struct ArrowKeys<ID: Hashable>: ViewModifier {
    let id: ID
    let ids: [ID]
    let focus: FocusState<ID?>.Binding
    let axis: Axis

    func body(content: Content) -> some View {
        content
            .focused(focus, equals: id)
            .onKeyPress(keys: axis == .horizontal ? [.leftArrow, .rightArrow] : [.upArrow, .downArrow]) { press in
                let back = press.key == .leftArrow || press.key == .upArrow
                guard let next = ArrowKeyOrder.neighbour(of: id, in: ids, back: back) else { return .ignored }
                focus.wrappedValue = next
                return .handled
            }
    }
}
#endif

#if os(iOS)
/// The keys of a mark a screen keeps itself, on an iPad and an iPhone: the arrow keys and Tab move it, and
/// Return or Space presses what it is on. They are heard only while the screen is the one that is seen, and
/// are for screens that have no field to type in.
///
/// They are UIKit's key commands because an iPad looks for something of its own to focus with Tab and the
/// arrow keys first, and a SwiftUI shortcut then hears nothing of them. A key command can ask to go before.
struct MarkKeys: UIViewRepresentable {
    let isActive: Bool
    let move: (GridKeys.Direction) -> Void
    /// One further (1) or back (-1) in reading order.
    let step: (Int) -> Void
    let press: () -> Void
    /// What Escape does, on a screen that closes with it.
    var escape: (() -> Void)?

    func makeUIView(context: Context) -> KeysView {
        let view = KeysView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: KeysView, context: Context) {
        view.keys = self
        view.listen()
    }

    final class KeysView: UIView {
        fileprivate var keys: MarkKeys?

        override var canBecomeFirstResponder: Bool { keys?.isActive ?? false }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            listen()
        }

        /// The keys go to the first responder, which this view is while its screen is the one that is seen.
        fileprivate func listen() {
            guard keys?.isActive == true else {
                if isFirstResponder { resignFirstResponder() }
                return
            }
            // A moment later: SwiftUI is in the middle of an update, and a sheet may still be on its way.
            Task { [weak self] in
                for _ in 0..<10 {
                    guard let self, self.window != nil, self.keys?.isActive == true, !self.isFirstResponder else { return }
                    if self.becomeFirstResponder() { return }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }

        private static let inputs: [(input: String, flags: UIKeyModifierFlags)] = [
            (UIKeyCommand.inputLeftArrow, []), (UIKeyCommand.inputRightArrow, []),
            (UIKeyCommand.inputUpArrow, []), (UIKeyCommand.inputDownArrow, []),
            ("\t", []), ("\t", .shift), ("\r", []), (" ", []), (UIKeyCommand.inputEscape, []),
        ]

        private let commands = KeysView.inputs.map { key in
            let command = UIKeyCommand(input: key.input, modifierFlags: key.flags, action: #selector(pressed))
            command.wantsPriorityOverSystemBehavior = true
            return command
        }

        override var keyCommands: [UIKeyCommand]? {
            keys?.escape == nil ? commands.filter { $0.input != UIKeyCommand.inputEscape } : commands
        }

        @objc private func pressed(_ command: UIKeyCommand) {
            guard let keys, keys.isActive else { return }
            switch command.input {
            case UIKeyCommand.inputLeftArrow: keys.move(.left)
            case UIKeyCommand.inputRightArrow: keys.move(.right)
            case UIKeyCommand.inputUpArrow: keys.move(.up)
            case UIKeyCommand.inputDownArrow: keys.move(.down)
            case "\t": keys.step(command.modifierFlags.contains(.shift) ? -1 : 1)
            case UIKeyCommand.inputEscape: keys.escape?()
            default: keys.press()
            }
        }
    }
}
#endif

enum ArrowKeyOrder {
    /// The one before or after `id` in a row or a list, or nil at its end: the focus then stays.
    static func neighbour<ID: Hashable>(of id: ID, in ids: [ID], back: Bool) -> ID? {
        guard let index = ids.firstIndex(of: id) else { return nil }
        let next = index + (back ? -1 : 1)
        return ids.indices.contains(next) ? ids[next] : nil
    }
}

extension View {
    /// For a screen or a sheet: its buttons and switches take the keyboard's focus (see `KeyReach`).
    func keyReach() -> some View {
        #if os(macOS)
        buttonStyle(KeyReachButtonStyle())
            .toggleStyle(KeyReachToggleStyle())
        #else
        self
        #endif
    }

    /// For a sheet that has no Cancel of its own: Escape does `close`, and nothing else happens.
    func escapeCloses(_ close: @escaping () -> Void) -> some View {
        #if os(iOS) || os(macOS)
        background {
            // A button nobody sees or reaches, for its key alone. It names its style, so the focus
            // does not stop at it.
            Button("", action: close)
                .buttonStyle(.plain)
                #if os(iOS)
                .keyboardShortcut(.escape, modifiers: [])
                #else
                .keyboardShortcut(.cancelAction)
                #endif
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
        #else
        self
        #endif
    }

    /// For the button of a question that deletes or throws something away. Escape is Cancel and Return
    /// does nothing there, and a Mac's own dialogs do not let Tab at their buttons: Command-Delete
    /// presses it, as in the questions of the system's own apps.
    func pressedByCommandDelete() -> some View {
        #if os(iOS) || os(macOS)
        keyboardShortcut(.delete, modifiers: .command)
        #else
        self
        #endif
    }

    /// The look of a button, and the keyboard's focus with it (see `KeyReachButtonStyle`).
    func pressStyle<S: ButtonStyle>(_ style: S) -> some View {
        #if os(macOS)
        buttonStyle(KeyReachButtonStyle())
            .buttonStyle(style)
        #else
        buttonStyle(style)
        #endif
    }

    func pressStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View {
        #if os(macOS)
        buttonStyle(KeyReachButtonStyle())
            .buttonStyle(style)
        #else
        buttonStyle(style)
        #endif
    }

    /// For a slider or a picker, which the system gives the focus only with its setting on: it takes the
    /// focus, and the left and right arrow keys call `move` with -1 and 1.
    func arrowsMove(_ move: @escaping (Int) -> Void) -> some View {
        #if os(macOS)
        focusable(false)
            .focusable()
            .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
                move(press.key == .leftArrow ? -1 : 1)
                return .handled
            }
        #else
        self
        #endif
    }

    /// One of a row (`.horizontal`) or a list (`.vertical`) of things that take the focus: the arrow
    /// keys along it move the focus to the one before and the one after.
    func arrowKeys<ID: Hashable>(_ id: ID, among ids: [ID], focus: FocusState<ID?>.Binding, along axis: Axis) -> some View {
        #if os(macOS)
        modifier(ArrowKeys(id: id, ids: ids, focus: focus, axis: axis))
        #else
        self
        #endif
    }
}

enum SliderKeys {
    /// How far one press of an arrow key moves a slider: a twentieth of its range, in whole steps and
    /// never less than one.
    static func stride(in range: ClosedRange<Double>, step: Double) -> Double {
        let twentieth = (range.upperBound - range.lowerBound) / 20
        guard step > 0 else { return twentieth }
        return max((twentieth / step).rounded(), 1) * step
    }

    /// The value after one press: `direction` is -1 or 1, and the ends of the range hold.
    static func moved(_ value: Double, by direction: Int, in range: ClosedRange<Double>, step: Double) -> Double {
        min(max(value + Double(direction) * stride(in: range, step: step), range.lowerBound), range.upperBound)
    }
}

/// A switch on a card of the app's own. In a list the system draws a switch; elsewhere a Mac would draw a
/// box to tick. It takes the focus as the switches of Settings do.
struct CardSwitchStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .toggleStyle(KeyReachToggleStyle())
            .toggleStyle(.switch)
        #else
        content.toggleStyle(.switch)
        #endif
    }
}
