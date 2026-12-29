import AppIntents

/// What Siri says when a request cannot be carried out.
enum ShowIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notConnected
    case unreachable
    case noLights
    case unknownShow
    /// The request named a room or zone the bridge does not have.
    case unknownPlace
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
        case .unknownPlace:
            "\(L10n.intentErrorUnknownPlace)"
        case .nothingToAdjust:
            "\(L10n.intentErrorNothingToAdjust)"
        case .microphoneDenied:
            "\(L10n.intentErrorMicrophoneDenied)"
        case .noSpeed(let name):
            "\(L10n.intentErrorNoSpeed(name))"
        }
    }
}

/// "Play Aurora in Light of Huedot". The app comes to the front where the system lets it, because only the
/// app plays a show in full: its steps, its flashes, its sound. Where it cannot come to the front (the
/// device is locked, the request came from another device) the show is put on the Hue Bridge, which
/// carries it on from the first moment (spec/on-the-bridge.md, section 4). It plays in the current place
/// unless the request names one.
struct PlayShowIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Light Show"
    static let description = IntentDescription(
        "Starts a light show in the room chosen in Light of Huedot, or in the one you name. The app opens to play it; where it cannot open, the Hue Bridge carries the show on.",
        categoryName: "Shows"
    )
    /// For systems before 26, which know nothing of `supportedModes`: there the app always opens.
    static let openAppWhenRun = true

    /// A Mac app plays behind other windows, so there the app simply opens, as before. Elsewhere the
    /// request starts in the background and decides in `comeForward` whether the app is to be seen.
    @available(iOS 26.0, macOS 26.0, *)
    static var supportedModes: IntentModes {
        #if os(macOS)
        .foreground(.immediate)
        #else
        [.background, .foreground(.dynamic)]
        #endif
    }

    @Parameter(title: "Show", requestValueDialog: "Which show?")
    var show: ShowEntity

    @Parameter(
        title: "Brightness",
        description: "From 10 to 100 percent. Leave empty to play the show as bright as it was last time.",
        inclusiveRange: (10, 100)
    )
    var brightness: Int?

    @Parameter(
        title: "Place",
        description: "A room or zone of your Hue Bridge. Leave empty to play in the place chosen in Light of Huedot."
    )
    var place: PlaceEntity?

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$show)") {
            \.$place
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
        try await comeForward()
        let outcome = await model.play(showID: show.id, placeID: place?.id)
        // The show was to go on without the app, and the bridge did not take it. Nothing is left
        // waiting, unseen, for the app to be opened: the lights are put back.
        if case .started = outcome, let placeID = place?.id ?? model.selectedGroup?.id, model.waitsForTheApp(placeID: placeID) {
            await model.stopAndSettle(placeID: placeID)
            throw ShowIntentError.unreachable
        }
        switch outcome {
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
        case .unknownPlace:
            throw ShowIntentError.unknownPlace
        case .microphoneDenied:
            throw ShowIntentError.microphoneDenied
        }
    }
}

extension PlayShowIntent {
    /// Brings the app to the screen where that is possible, and waits a moment for it to be there, so
    /// that the app plays the show itself. Where it is not possible, a show the bridge can carry on is
    /// started all the same; any other (demo mode, the switch in Settings off, the show that listens)
    /// asks the person to open the app.
    @MainActor
    private func comeForward() async throws {
        #if !os(macOS)
        await model.bootstrap()
        guard !model.playsHere else { return }
        if #available(iOS 26.0, visionOS 26.0, *) {
            let mode = systemContext.currentMode
            if mode != .foreground {
                let carried = model.startsWithoutTheApp(showID: show.id)
                guard mode.canContinueInForeground else {
                    if carried { return }
                    throw needsToContinueInForegroundError()
                }
                do {
                    try await continueInForeground(alwaysConfirm: false)
                } catch {
                    if carried { return }
                    throw error
                }
            }
        }
        // The app is on its way to the screen: the show starts when it is there.
        await model.untilItPlaysHere(within: 3)
        #endif
    }
}

/// "Stop the light show in Light of Huedot". Works without opening the app, also for a show the Hue
/// Bridge carries on. Without a place it stops the
/// shows of every place; with one, the show of that place only.
struct StopShowIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Light Show"
    static let description = IntentDescription(
        "Stops every show that is playing, or the one in the place you name, and puts the lights back the way they were.",
        categoryName: "Shows"
    )
    static let openAppWhenRun = false

    @Parameter(title: "Place", description: "Leave empty to stop the shows of every place.")
    var place: PlaceEntity?

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // A place the bridge does not have is refused; the request never means another place instead.
        if let place {
            await model.bootstrap()
            guard model.knows(placeID: place.id) else { throw ShowIntentError.unknownPlace }
        }
        let stopped = await model.stopAndSettle(placeID: place?.id)
        if stopped.count > 1 {
            return .result(dialog: "\(L10n.intentStopStoppedSeveral(stopped.count))")
        }
        if let name = stopped.first {
            return .result(dialog: "\(L10n.intentStopStopped(name))")
        }
        if let place {
            let name = model.place(withID: place.id).map(model.name(of:)) ?? place.name
            return .result(dialog: "\(L10n.intentStopNothingIn(name))")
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
