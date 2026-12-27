import AppIntents

/// What Siri says when a request cannot be carried out.
enum ShowIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notConnected
    case unreachable
    case noLights
    case unknownShow
    case nothingToAdjust
    case microphoneDenied
    /// The show, by name, has no speed setting.
    case noSpeed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notConnected:
            "\(L10n.intentErrorNotConnected)"
        case .unreachable:
            "\(L10n.intentErrorUnreachable)"
        case .noLights:
            "\(L10n.intentErrorNoLights)"
        case .unknownShow:
            "\(L10n.intentErrorUnknownShow)"
        case .nothingToAdjust:
            "\(L10n.intentErrorNothingToAdjust)"
        case .microphoneDenied:
            "\(L10n.intentErrorMicrophoneDenied)"
        case .noSpeed(let name):
            "\(L10n.intentErrorNoSpeed(name))"
        }
    }
}

/// "Play Aurora in Light of Huedot". The app comes to the front, because a show is sent from this device and
/// runs only while the app is on screen.
struct PlayShowIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Light Show"
    static let description = IntentDescription(
        "Starts a light show in the room chosen in Light of Huedot. The app opens, because a show runs only while the app is on screen.",
        categoryName: "Shows"
    )
    static let openAppWhenRun = true

    @available(iOS 26.0, macOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @Parameter(title: "Show", requestValueDialog: "Which show?")
    var show: ShowEntity

    @Parameter(
        title: "Brightness",
        description: "From 10 to 100 percent. Leave empty to play the show as bright as it was last time.",
        inclusiveRange: (10, 100)
    )
    var brightness: Int?

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$show)") {
            \.$brightness
        }
    }

    init() {}

    init(show: ShowEntity) {
        self.show = show
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let brightness {
            _ = model.setBrightness(percent: brightness, showID: show.id)
        }
        switch await model.play(showID: show.id) {
        case .started(let name, let place?, _):
            return .result(dialog: "\(L10n.intentPlayPlayingIn(name: name, place: place))")
        case .started(let name, nil, _):
            return .result(dialog: "\(L10n.intentPlayPlayingOnScreen(name))")
        case .notConnected:
            throw ShowIntentError.notConnected
        case .unreachable:
            throw ShowIntentError.unreachable
        case .noLights:
            throw ShowIntentError.noLights
        case .unknownShow:
            throw ShowIntentError.unknownShow
        case .microphoneDenied:
            throw ShowIntentError.microphoneDenied
        }
    }
}

/// "Stop the light show in Light of Huedot". Works without opening the app.
struct StopShowIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Light Show"
    static let description = IntentDescription(
        "Stops the show that is playing and puts the lights back the way they were.",
        categoryName: "Shows"
    )
    static let openAppWhenRun = false

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let name = await model.stopAndSettle() {
            return .result(dialog: "\(L10n.intentStopStopped(name))")
        }
        return .result(dialog: "No show is playing.")
    }
}

/// Opens a show's screen without starting it. Spotlight runs this when a show is tapped in a search.
struct OpenShowIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Light Show"
    static let description = IntentDescription("Opens a show in Light of Huedot without starting it.", categoryName: "Shows")

    @Parameter(title: "Show", requestValueDialog: "Which show?")
    var target: ShowEntity

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard await model.reveal(showID: target.id) else {
            throw model.show(id: target.id) == nil ? ShowIntentError.unknownShow : ShowIntentError.notConnected
        }
        return .result()
    }
}

/// "Set Light of Huedot brightness". Changes the show that is playing, or the one named.
struct SetShowBrightnessIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Light Show Brightness"
    static let description = IntentDescription(
        "Sets how bright a show plays, from 10 to 100 percent. Without a show it changes the one that is playing.",
        categoryName: "Shows"
    )
    static let openAppWhenRun = false

    @Parameter(
        title: "Brightness",
        description: "From 10 to 100 percent.",
        inclusiveRange: (10, 100),
        requestValueDialog: "How bright, from 10 to 100 percent?"
    )
    var brightness: Int

    @Parameter(title: "Show", description: "Leave empty to change the show that is playing.")
    var show: ShowEntity?

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Set the brightness of \(\.$show) to \(\.$brightness) percent")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let change = model.setBrightness(percent: brightness, showID: show?.id) else {
            throw show == nil ? ShowIntentError.nothingToAdjust : ShowIntentError.unknownShow
        }
        return .result(dialog: "\(L10n.intentBrightnessDone(show: change.show, percent: change.percent))")
    }
}
