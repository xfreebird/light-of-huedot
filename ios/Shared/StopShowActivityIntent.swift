// Live Activities are an iPhone and iPad feature; the Mac app has a menu bar item in their place.
#if os(iOS)
import AppIntents

/// The Stop button on the Lock Screen and in the Dynamic Island. The widget extension only names it as
/// the button's action; the system then runs it inside the app, in the background, where the show is.
struct StopShowActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Light Show"
    /// The same thing is offered to Siri and Shortcuts as "Stop Light Show"; this one is only for the button.
    static let isDiscoverable = false

    /// What stopping does. The app sets it when it starts; the widget extension never does.
    @MainActor static var stop: (() async -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        await Self.stop?()
        return .result()
    }
}
#endif
