// Live Activities are an iPhone and iPad feature; the Mac app has a menu bar item in their place.
#if os(iOS)
import AppIntents

/// The Stop buttons on the Lock Screen and in the Dynamic Island. The widget extension only names it as
/// a button's action; the system then runs it inside the app, in the background, where the shows are.
struct StopShowActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Light Show"
    /// The same thing is offered to Siri and Shortcuts as "Stop Light Show"; this one is only for the button.
    static let isDiscoverable = false

    /// The place whose show the button stops. Without one it stops the shows of every place.
    @Parameter(title: "Place")
    var placeID: String?

    /// What stopping does, for one place or with nil for all. The app sets it when it starts; the widget
    /// extension never does.
    @MainActor static var stop: ((String?) async -> Void)?

    init() {}

    init(placeID: String?) {
        self.placeID = placeID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await Self.stop?(placeID)
        return .result()
    }
}
#endif
