// The home screen widgets are the iPhone and iPad app's (spec/widgets.md).
#if os(iOS)
import Foundation
import Observation
import WidgetKit

/// Tells the widgets what plays, and does what their buttons ask for.
@MainActor
final class WidgetDesk {
    private let model: AppModel
    private let file: URL?
    private let reload: () -> Void
    private let now: () -> Date
    private var told: WidgetState?
    private var note: WidgetState.Note?

    /// Call once, when the app starts.
    static func connect(_ model: AppModel) -> WidgetDesk {
        let desk = WidgetDesk(model)
        StartShowWidgetIntent.start = { [weak desk] showID, placeID in
            await desk?.start(showID: showID, placeID: placeID)
        }
        desk.follow()
        return desk
    }

    init(
        _ model: AppModel, file: URL? = WidgetState.file, now: @escaping () -> Date = Date.init,
        reload: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) {
        self.model = model
        self.file = file
        self.now = now
        self.reload = reload
        told = WidgetState.load(from: file)
        note = told?.note
    }

    /// Writes what the widgets show whenever any of it changes, for as long as the app runs.
    func follow() {
        withObservationTracking {
            tell()
        } onChange: { [weak self] in
            // Said before the change has happened: looked at when it has.
            Task { @MainActor in self?.follow() }
        }
    }

    /// Writes what is true now, if it is not what the widgets were told last.
    func tell() {
        // Before the app has read what it remembers it knows nothing the widgets do not know better.
        guard model.phase != .launching else { return }
        let state = state()
        guard state != told else { return }
        told = state
        state.save(to: file)
        reload()
    }

    /// Starts a show as its Play button would. Off screen the Hue Bridge carries it on from the first moment;
    /// a show it does not take is not left waiting unseen, and the widget says why.
    func start(showID: String, placeID: String?) async {
        note = nil
        await model.bootstrap()
        let outcome = await model.play(showID: showID, placeID: placeID)
        var problem = Self.problem(outcome)
        if problem == nil, let place = placeID ?? model.selectedGroup?.id, model.waitsForTheApp(placeID: place) {
            await model.stopAndSettle(placeID: place)
            problem = L10n.intentErrorUnreachable
        }
        note = problem.map { WidgetState.Note(showID: showID, text: $0, at: now()) }
        // The system may suspend the app as soon as the button's work is done.
        tell()
    }

    static func problem(_ outcome: AppModel.PlayOutcome) -> String? {
        switch outcome {
        case .started: nil
        case .notConnected: L10n.widgetConnectFirst
        case .unreachable: L10n.intentErrorUnreachable
        case .noLights: L10n.intentErrorNoLights
        case .unknownShow: L10n.intentErrorUnknownShow
        case .unknownPlace: L10n.intentErrorUnknownPlace
        case .microphoneDenied: L10n.intentErrorMicrophoneDenied
        }
    }

    private func state() -> WidgetState {
        let list = model.placeList
        var places = list.all.map { WidgetState.Place(id: $0.id, name: $0.name, bridge: list.bridgeName($0.bridgeID)) }
        // Of a bridge that has not answered yet the places are those it had.
        if !model.isDemo, let told {
            let known = Set(places.compactMap { PlaceID.bridge($0.id) })
            let silent = Set(model.bridges.map(\.id)).subtracting(known)
            places += told.places.filter { PlaceID.bridge($0.id).map(silent.contains) ?? false }
        }
        return WidgetState(
            isConnected: model.phase == .ready,
            startsWithoutApp: model.startsWithoutTheApp,
            // Until one is chosen the app has one all the same; of a bridge that has not answered, the chosen one.
            currentPlaceID: model.selectedGroup?.id ?? model.selectedGroupID,
            places: places,
            ownShows: model.customShows.map {
                WidgetState.Show(id: $0.id, name: $0.config.name, colors: $0.config.palette.map(ShowActivityController.hex))
            },
            playing: ShowActivityController.state(for: model.playback),
            note: note
        )
    }
}
#endif
