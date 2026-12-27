import AppIntents

/// "What's playing in Light of Huedot?" Hands the show on to the next step of a shortcut.
struct GetPlayingShowIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Playing Light Show"
    static let description = IntentDescription(
        "Gives the show that is playing, or nothing when none is. Use it to decide what a shortcut does next.",
        categoryName: "Shows",
        resultValueName: "Playing Show"
    )
    static let openAppWhenRun = false

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ShowEntity?> & ProvidesDialog {
        guard let config = model.activeShow else {
            return .result(value: nil, dialog: "No show is playing.")
        }
        return .result(value: ShowEntity(config), dialog: "\(L10n.intentPlayingIsPlaying(config.name))")
    }
}

/// "Set Light of Huedot speed". Changes the show that is playing, or the one named.
struct SetShowSpeedIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Light Show Speed"
    static let description = IntentDescription(
        "Sets how fast a show plays, from 25 to 200 percent of its own pace. Without a show it changes the one that is playing.",
        categoryName: "Shows"
    )
    static let openAppWhenRun = false

    @Parameter(
        title: "Speed",
        description: "From 25 to 200 percent. 100 is the show's own pace.",
        inclusiveRange: (25, 200),
        requestValueDialog: "How fast, from 25 to 200 percent?"
    )
    var speed: Int

    @Parameter(title: "Show", description: "Leave empty to change the show that is playing.")
    var show: ShowEntity?

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Set the speed of \(\.$show) to \(\.$speed) percent")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = show.map { model.show(id: $0.id) } ?? model.activeShow
        if let target, target.pattern == .sound {
            throw ShowIntentError.noSpeed(target.name)
        }
        guard let change = model.setSpeed(percent: speed, showID: show?.id) else {
            throw show == nil ? ShowIntentError.nothingToAdjust : ShowIntentError.unknownShow
        }
        return .result(dialog: "\(L10n.intentSpeedDone(show: change.show, percent: change.percent))")
    }
}

/// Why the assistant on this device cannot answer.
enum AssistantIntentError: Error, CustomLocalizedStringResourceConvertible {
    case unavailable(AssistantAvailability)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unavailable(.needsAppleIntelligence):
            "\(L10n.assistantNeedsAppleIntelligence)"
        case .unavailable(.preparing):
            "\(L10n.assistantPreparing)"
        case .unavailable:
            "\(L10n.assistantUnsupported)"
        }
    }
}

/// "Ask Light of Huedot". Takes a wish in plain words ("something calm and blue for reading") and lets the
/// assistant on this device pick a show, or make a new one, and play it. The app comes to the front,
/// because a show runs only while the app is on screen.
struct AskAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask for a Light Show"
    static let description = IntentDescription(
        "Say what you want in your own words, such as “something calm for reading”. Apple Intelligence works it out on this device: it picks a show or makes a new one, and plays it.",
        categoryName: "Shows"
    )
    static let openAppWhenRun = true

    @available(iOS 26.0, macOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @Parameter(title: "Request", requestValueDialog: "What would you like the lights to do?")
    var request: String

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Ask for \(\.$request)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let availability = ShowAssistantSupport.availability
        guard availability == .ready else {
            throw AssistantIntentError.unavailable(availability)
        }
        await model.bootstrap()
        let conversation = AssistantConversation(model: model)
        let answer = await conversation.ask(request)
        return .result(dialog: "\(answer)")
    }
}
