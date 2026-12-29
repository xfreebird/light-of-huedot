import CAdwaita
import Foundation

/// What plays, at the bottom of the home screen whatever is scrolled: a row for each place, with its show and
/// a Stop, and Stop all when there are several. A row opens the show's screen, for the place it plays in.
@MainActor
final class NowPlayingBar {
    let root = gtk_revealer_new()!
    private let model: AppModel
    private let rows = vbox(spacing: 6)
    private let scroller = gtk_scrolled_window_new()!
    private var watcher: Watcher?
    /// Gets the focus when the last show was stopped from here.
    private let afterwards: Widget

    init(model: AppModel, afterwards: Widget) {
        self.model = model
        self.afterwards = afterwards
        // A home where many rooms play scrolls here, so that the shows above stay in sight.
        gtk_scrolled_window_set_max_content_height(scroller.cast(), 230)
        gtk_scrolled_window_set_propagate_natural_height(scroller.cast(), 1)
        gtk_scrolled_window_set_child(scroller.cast(), rows)
        let bar = vbox()
        addClasses(bar, "huedot-bar")
        append(bar, scroller)
        let clamp = adw_clamp_new()!
        adw_clamp_set_maximum_size(clamp.cast(), 620)
        adw_clamp_set_child(clamp.cast(), bar)
        setMargins(clamp, top: 6, bottom: 12, start: 16, end: 16)
        gtk_revealer_set_child(root.cast(), clamp)
        gtk_revealer_set_transition_type(root.cast(), GTK_REVEALER_TRANSITION_TYPE_SLIDE_UP)
        watcher = Watcher { [weak self] in self?.show() }
        keepAlive(self, with: root)
    }

    private func show() {
        let sessions = model.sessions
        gtk_revealer_set_reveal_child(root.cast(), sessions.isEmpty ? 0 : 1)
        guard !sessions.isEmpty else {
            // While the bar goes away it still shows what it showed, but takes no more presses.
            if holdsFocus(root) { gtk_widget_grab_focus(afterwards) }
            gtk_widget_set_sensitive(rows, 0)
            return
        }
        gtk_widget_set_sensitive(rows, 1)
        // A bar that may scroll is never lower than its scroll bar, which a single row is.
        gtk_scrolled_window_set_policy(scroller.cast(), GTK_POLICY_NEVER, sessions.count > 3 ? GTK_POLICY_AUTOMATIC : GTK_POLICY_NEVER)
        keepingFocus(in: rows) {
            removeChildren(rows)
            if sessions.count > 1 {
                let heading = hbox(spacing: 12)
                let count = label(L10n.playingInPlaces(sessions.count), "heading")
                gtk_widget_set_hexpand(count, 1)
                let stopAll = button(L10n.playingStopAll, "pill", "huedot-small") { [weak self] in
                    self?.model.stopAll()
                }
                gtk_widget_set_tooltip_text(stopAll, Shortcut.stopAll.tooltip(L10n.playingStopAll))
                setFocusKey(stopAll, "stop all")
                append(heading, count, stopAll)
                append(rows, heading)
            }
            for session in sessions {
                append(rows, row(for: session))
            }
        }
    }

    private func row(for session: PlaySession) -> Widget {
        let place = session.place, show = session.show
        let words = vbox(spacing: 0)
        gtk_widget_set_valign(words, GTK_ALIGN_CENTER)
        let state = session.isPaused || session.isOnBridge
            ? L10n.commonTwoParts(first: place.name, second: session.stateWord)
            : L10n.homePlayingIn(place.name)
        append(words, label(show.name, "huedot-card-name"), label(state, "huedot-secondary", "caption"))
        let open = gtk_button_new()!
        addClasses(open, "flat", "huedot-now-playing")
        gtk_button_set_child(open.cast(), words)
        gtk_widget_set_hexpand(open, 1)
        setFocusKey(open, "open " + place.id)
        onSignal(open, "clicked") { [weak self] in
            self?.model.select(groupID: place.id)
            self?.model.path = [.show(show.id)]
        }
        let row = hbox(spacing: 12)
        append(row, open, stopButton(model, session))
        return row
    }
}
