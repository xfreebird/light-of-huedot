import AppIntents
import SwiftUI
import WidgetKit

// The home screen widgets (spec/widgets.md): one show, or four side by side with what plays above them.

/// A show in a widget: what a tile needs to draw it.
struct WidgetShow: AppEntity, Hashable, Sendable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Light Show")
    static let defaultQuery = WidgetShowQuery()

    let id: String
    let name: String
    let palette: [RGB]

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    /// The ones the wide widget has until others are chosen. The first is the small widget's.
    static let usual = ["campfire", "sunset", "ocean", "aurora"]

    /// The built-in shows and the person's own, without the one that listens: only the app on the screen may
    /// use the microphone.
    static func all(_ state: WidgetState?) -> [WidgetShow] {
        ShowCatalog.all.filter { $0.pattern != .sound }.map { WidgetShow(id: $0.id, name: $0.name, palette: $0.palette) }
            + (state?.ownShows ?? []).map { WidgetShow(id: $0.id, name: $0.name, palette: $0.colors.map { RGB(hex: UInt32($0)) }) }
    }

    /// The chosen shows as they are now, and the usual ones in the place of those that are gone or were
    /// never chosen: always `count`, and none twice unless it was chosen twice.
    static func tiles(_ chosen: [String], count: Int, state: WidgetState?) -> [WidgetShow] {
        let shows = Dictionary(all(state).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var tiles = chosen.compactMap { shows[$0] }
        for id in usual where tiles.count < count && !tiles.contains(where: { $0.id == id }) {
            if let show = shows[id] {
                tiles.append(show)
            }
        }
        return Array(tiles.prefix(count))
    }
}

struct WidgetShowQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetShow] {
        let shows = WidgetShow.all(WidgetState.load())
        return identifiers.compactMap { id in shows.first { $0.id == id } }
    }

    func entities(matching string: String) async throws -> [WidgetShow] {
        WidgetShow.all(WidgetState.load()).filter { $0.name.localizedStandardContains(string) }
    }

    func suggestedEntities() async throws -> [WidgetShow] {
        WidgetShow.all(WidgetState.load())
    }
}

/// A room or zone, or whichever is chosen in the app.
struct WidgetPlace: AppEntity, Hashable, Sendable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Place")
    static let defaultQuery = WidgetPlaceQuery()

    static let current = WidgetPlace(id: "current", name: L10n.widgetCurrentPlace, bridge: nil)

    let id: String
    let name: String
    let bridge: String?

    /// What the app is asked for: nil stands for the place that is chosen there.
    var placeID: String? { id == Self.current.id ? nil : id }

    var displayRepresentation: DisplayRepresentation {
        bridge.map { DisplayRepresentation(title: "\(name)", subtitle: "\($0)") } ?? DisplayRepresentation(title: "\(name)")
    }
}

struct WidgetPlaceQuery: EntityQuery {
    /// A place that is gone comes back as itself, so that its button is refused. Were it left out, the widget
    /// would start shows somewhere else.
    func entities(for identifiers: [String]) async throws -> [WidgetPlace] {
        let places = Self.places()
        return identifiers.map { id in places.first { $0.id == id } ?? WidgetPlace(id: id, name: id, bridge: nil) }
    }

    func suggestedEntities() async throws -> [WidgetPlace] {
        Self.places()
    }

    func defaultResult() async -> WidgetPlace? { .current }

    private static func places() -> [WidgetPlace] {
        [.current] + (WidgetState.load()?.places ?? []).map { WidgetPlace(id: $0.id, name: $0.name, bridge: $0.bridge) }
    }
}

struct OneShowConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Light Show"

    @Parameter(title: "Show")
    var show: WidgetShow?

    @Parameter(title: "Place")
    var place: WidgetPlace?
}

struct ShowsConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Shows"

    @Parameter(title: "Shows", size: 4)
    var shows: [WidgetShow]?

    @Parameter(title: "Place")
    var place: WidgetPlace?
}

struct ShowsEntry: TimelineEntry {
    let date: Date
    let shows: [WidgetShow]
    let placeID: String?
    let state: WidgetState

    /// There is no timetable: the app says when something has changed. Only a note goes by itself.
    static func timeline(_ chosen: [String], count: Int, placeID: String?) -> Timeline<ShowsEntry> {
        let state = WidgetState.load() ?? WidgetState()
        let shows = WidgetShow.tiles(chosen, count: count, state: state)
        let now = Date()
        var entries = [ShowsEntry(date: now, shows: shows, placeID: placeID, state: state)]
        if let note = state.note(at: now) {
            entries.append(ShowsEntry(date: note.at.addingTimeInterval(WidgetState.Note.seconds), shows: shows, placeID: placeID, state: state))
        }
        return Timeline(entries: entries, policy: .never)
    }

    static func sample(count: Int) -> ShowsEntry {
        ShowsEntry(date: .now, shows: WidgetShow.tiles([], count: count, state: nil), placeID: nil, state: WidgetState())
    }
}

struct OneShowProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShowsEntry { .sample(count: 1) }

    func snapshot(for configuration: OneShowConfiguration, in context: Context) async -> ShowsEntry {
        context.isPreview ? .sample(count: 1) : await timeline(for: configuration, in: context).entries[0]
    }

    func timeline(for configuration: OneShowConfiguration, in context: Context) async -> Timeline<ShowsEntry> {
        ShowsEntry.timeline([configuration.show?.id].compactMap { $0 }, count: 1, placeID: configuration.place?.placeID)
    }
}

struct ShowsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShowsEntry { .sample(count: 4) }

    func snapshot(for configuration: ShowsConfiguration, in context: Context) async -> ShowsEntry {
        context.isPreview ? .sample(count: 4) : await timeline(for: configuration, in: context).entries[0]
    }

    func timeline(for configuration: ShowsConfiguration, in context: Context) async -> Timeline<ShowsEntry> {
        ShowsEntry.timeline((configuration.shows ?? []).map(\.id), count: 4, placeID: configuration.place?.placeID)
    }
}

struct OneShowWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "one-show", intent: OneShowConfiguration.self, provider: OneShowProvider()) { entry in
            OneShowView(entry: entry)
        }
        .configurationDisplayName(L10n.widgetShowName)
        .description(L10n.widgetShowDetail)
        .supportedFamilies([.systemSmall])
    }
}

struct ShowsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "shows", intent: ShowsConfiguration.self, provider: ShowsProvider()) { entry in
            ShowsView(entry: entry)
        }
        .configurationDisplayName(L10n.widgetShowsName)
        .description(L10n.widgetShowsDetail)
        .supportedFamilies([.systemMedium])
    }
}

/// One show: its picture is the widget, with the name and the button over it.
private struct OneShowView: View {
    let entry: ShowsEntry

    var body: some View {
        if let show = entry.shows.first {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Spacer()
                    if entry.state.isConnected {
                        ShowButton(show: show, entry: entry, size: 40)
                    }
                }
                Spacer(minLength: 0)
                Text(show.name)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(line(for: show))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(entry.state.isConnected ? ShowLinkOut.show(show.id, placeID: entry.placeID) : ShowLinkOut.app)
            .containerBackground(for: .widget) {
                ZStack {
                    ShowStill(show: show)
                    // The words stay readable over any picture.
                    LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                }
            }
        }
    }

    private func line(for show: WidgetShow) -> String {
        if !entry.state.isConnected { return L10n.widgetConnectFirst }
        if let note = entry.state.note(at: entry.date), note.showID == show.id { return note.text }
        if let playing = entry.playing(show) {
            let isPaused = playing.isPaused ? L10n.commonPaused : playing.isOnBridge ? L10n.commonOnTheBridge : L10n.commonPlaying
            return L10n.commonTwoParts(first: playing.place, second: isPaused)
        }
        let id = entry.placeID ?? entry.state.currentPlaceID
        return entry.state.places.first { $0.id == id }?.name ?? ""
    }
}

/// Four shows, and above them what plays with a button that stops it all.
private struct ShowsView: View {
    let entry: ShowsEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(line)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                if entry.state.playing.placeCount > 0 {
                    Button(intent: StopShowActivityIntent(placeID: nil)) {
                        Label(entry.state.playing.placeCount > 1 ? L10n.playingStopAll : L10n.commonStop, systemImage: "stop.fill")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .fixedSize()
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(.indigo)
                }
            }
            .frame(minHeight: 28)
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(entry.shows.enumerated()), id: \.offset) { _, show in
                    tile(show)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(ShowLinkOut.app)
        .containerBackground(.background, for: .widget)
    }

    private var line: String {
        if !entry.state.isConnected { return L10n.widgetConnectFirst }
        return entry.state.note(at: entry.date)?.text ?? entry.state.playingLine
    }

    private func tile(_ show: WidgetShow) -> some View {
        VStack(spacing: 3) {
            Link(destination: entry.state.isConnected ? ShowLinkOut.show(show.id, placeID: entry.placeID) : ShowLinkOut.app) {
                Color.clear
                    .overlay { ShowStill(show: show) }
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .accessibilityLabel(show.name)
            .overlay(alignment: .bottomTrailing) {
                if entry.state.isConnected {
                    ShowButton(show: show, entry: entry, size: 32)
                        .padding(4)
                }
            }
            Text(show.name)
                .font(.caption2)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Starts the show, or stops it when it plays in the widget's place. Where a show cannot start without the
/// app, it opens the show's screen.
private struct ShowButton: View {
    let show: WidgetShow
    let entry: ShowsEntry
    let size: CGFloat

    var body: some View {
        if let playing = entry.playing(show) {
            Button(intent: StopShowActivityIntent(placeID: playing.id)) { symbol("stop.fill") }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.playingStopIn(name: show.name, place: playing.place))
        } else if entry.state.startsWithoutApp {
            Button(intent: StartShowWidgetIntent(showID: show.id, placeID: entry.placeID)) { symbol("play.fill") }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.widgetStart(show.name))
        } else {
            Link(destination: ShowLinkOut.show(show.id, placeID: entry.placeID)) { symbol("play.fill") }
                .accessibilityLabel(show.name)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(.black.opacity(0.55), in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
            .contentShape(Circle())
    }
}

/// The show's drawing, filling what it is given.
private struct ShowStill: View {
    let show: WidgetShow

    var body: some View {
        if let picture = ShowPicture.draw(showID: show.id, palette: show.palette, width: 480, height: 480) {
            Image(decorative: picture, scale: 1)
                .resizable()
                .keepsItsColours()
                .scaledToFill()
        }
    }
}

private extension Image {
    /// On a tinted home screen the picture stays a picture.
    func keepsItsColours() -> some View {
        Group {
            if #available(iOS 18.0, *) {
                widgetAccentedRenderingMode(.fullColor)
            } else {
                self
            }
        }
    }
}

private extension ShowsEntry {
    /// Where this show plays, if it is what plays in the widget's place.
    func playing(_ show: WidgetShow) -> ShowActivityAttributes.ContentState.Place? {
        state.playing(in: placeID).flatMap { $0.showID == show.id ? $0 : nil }
    }
}
