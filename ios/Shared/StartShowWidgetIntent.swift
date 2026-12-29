// The home screen widgets are the iPhone and iPad app's (spec/widgets.md).
#if os(iOS)
import AppIntents

/// The start button of a show in a widget. As with `StopShowActivityIntent` the widget extension only names it,
/// and the system runs it inside the app, in the background, where the shows are.
struct StartShowWidgetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Play Light Show"
    /// The same thing is offered to Siri and Shortcuts as "Play Light Show"; this one is only for the button.
    static let isDiscoverable = false

    @Parameter(title: "Show")
    var showID: String

    /// Without one the show plays in the place that is chosen in the app.
    @Parameter(title: "Place")
    var placeID: String?

    /// The app sets it when it starts; the widget extension never does.
    @MainActor static var start: ((_ showID: String, _ placeID: String?) async -> Void)?

    init() {}

    init(showID: String, placeID: String?) {
        self.showID = showID
        self.placeID = placeID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await Self.start?(showID, placeID)
        return .result()
    }
}
#endif
