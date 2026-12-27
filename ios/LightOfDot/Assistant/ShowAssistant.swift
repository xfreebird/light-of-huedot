import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether this device can answer a request made in plain words. The answer comes from the language
/// model Apple Intelligence keeps on the device, so nothing that is typed or said leaves it.
enum AssistantAvailability: Equatable, Sendable {
    case ready
    /// The device could, but Apple Intelligence is switched off in Settings.
    case needsAppleIntelligence
    /// The model is still being downloaded or set up.
    case preparing
    /// An older iOS version, or a device without Apple Intelligence.
    case unsupported

    var explanation: String {
        switch self {
        case .ready:
            L10n.assistantIntro
        case .needsAppleIntelligence:
            L10n.assistantNeedsAppleIntelligence
        case .preparing:
            L10n.assistantPreparing
        case .unsupported:
            L10n.assistantUnsupported
        }
    }
}

enum ShowAssistantSupport {
    static var availability: AssistantAvailability {
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, macOS 26.0, *) else { return .unsupported }
        switch SystemLanguageModel.default.availability {
        case .available:
            return .ready
        case .unavailable(.appleIntelligenceNotEnabled):
            return .needsAppleIntelligence
        case .unavailable(.modelNotReady):
            return .preparing
        case .unavailable:
            return .unsupported
        @unknown default:
            return .unsupported
        }
        #else
        return .unsupported
        #endif
    }
}

/// One conversation with the assistant: what was asked and what it answered, for the screen and for Siri.
@MainActor
@Observable
final class AssistantConversation {
    struct Exchange: Identifiable, Equatable {
        let id: Int
        var request: String
        /// nil while the assistant is working on it.
        var answer: String?
        var failed = false
    }

    static let failureText = L10n.assistantFailed

    private(set) var exchanges: [Exchange] = []
    private(set) var isWorking = false

    @ObservationIgnored private let hands: AssistantHands
    /// The `ShowAssistantEngine`, kept between requests so "make it dimmer" knows what came before.
    /// Untyped because the type only exists from iOS 26.
    @ObservationIgnored private var engine: AnyObject?

    init(model: AppModel) {
        hands = AssistantHands(model: model)
    }

    /// Carries out `text` and returns what the assistant said. Does nothing while a request is running.
    @discardableResult
    func ask(_ text: String) async -> String {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !isWorking else { return "" }
        isWorking = true
        defer { isWorking = false }
        let index = exchanges.count
        exchanges.append(Exchange(id: index, request: request))

        let availability = ShowAssistantSupport.availability
        var answer = availability.explanation
        var failed = true
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), availability == .ready {
            if let reply = await reply(to: request) {
                answer = reply
                failed = false
            } else {
                answer = Self.failureText
            }
        }
        #endif
        exchanges[index].answer = answer
        exchanges[index].failed = failed
        return answer
    }

    #if canImport(FoundationModels)
    /// A failed request is tried once more in a fresh session: the usual cause is a conversation that has
    /// grown past what the model can hold, and a fresh one fixes that.
    @available(iOS 26.0, macOS 26.0, *)
    private func reply(to request: String) async -> String? {
        for _ in 0..<2 {
            let engine = (self.engine as? ShowAssistantEngine) ?? ShowAssistantEngine(hands: hands)
            self.engine = engine
            if let reply = try? await engine.respond(to: request), !reply.isEmpty {
                return reply
            }
            self.engine = nil
        }
        return nil
    }
    #endif
}

#if canImport(FoundationModels)

/// The language model with the app's tools in its hands. It decides which tool a request needs, calls it,
/// reads what happened and says so in a sentence.
@available(iOS 26.0, macOS 26.0, *)
@MainActor
final class ShowAssistantEngine {
    private let session: LanguageModelSession

    init(hands: AssistantHands) {
        session = LanguageModelSession(
            tools: [PlayShowTool(hands: hands), StopShowTool(hands: hands), TuneShowTool(hands: hands), MakeShowTool(hands: hands)],
            instructions: Self.instructions(shows: hands.showList)
        )
    }

    func respond(to request: String) async throws -> String {
        try await session.respond { request }.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func instructions(shows: String) -> String {
        """
        You control the lights for the app Light of Huedot. The person says what they want in their own \
        words. Do it with the tools. Do not ask questions unless the request cannot be understood.
        - If one of the shows below fits, call play_show with its id.
        - If none fits, call make_show to create a new one, then call play_show with the id it returns.
        - To stop, call stop_show.
        - To make the playing show brighter, dimmer, faster or slower, call tune_show.
        When the tools have answered, reply in one short sentence that says what happened. Only say what a \
        tool confirmed.

        Shows, as "id: name. what it looks like":
        \(shows)
        """
    }
}

@available(iOS 26.0, macOS 26.0, *)
struct PlayShowTool: Tool {
    let name = "play_show"
    let description = "Starts a light show by its id."
    let hands: AssistantHands

    @Generable
    struct Arguments {
        @Guide(description: "The id of the show, from the list or from make_show")
        var showID: String
        @Guide(description: "Brightness in percent, 10 to 100. 0 keeps the show's own brightness.", .range(0...100))
        var brightness: Int
    }

    func call(arguments: Arguments) async throws -> String {
        await hands.play(showID: arguments.showID, brightness: arguments.brightness)
    }
}

@available(iOS 26.0, macOS 26.0, *)
struct StopShowTool: Tool {
    let name = "stop_show"
    let description = "Stops the show that is playing and puts the lights back the way they were."
    let hands: AssistantHands

    @Generable
    struct Arguments {
        @Guide(description: "Always true")
        var confirm: Bool
    }

    func call(arguments: Arguments) async throws -> String {
        await hands.stop()
    }
}

@available(iOS 26.0, macOS 26.0, *)
struct TuneShowTool: Tool {
    let name = "tune_show"
    let description = "Changes how bright or how fast the playing show is."
    let hands: AssistantHands

    @Generable
    struct Arguments {
        @Guide(description: "Brightness in percent, 10 to 100. 0 leaves it as it is.", .range(0...100))
        var brightness: Int
        @Guide(description: "Speed in percent of the show's own pace, 25 to 200. 0 leaves it as it is.", .range(0...200))
        var speed: Int
    }

    func call(arguments: Arguments) async throws -> String {
        await hands.tune(brightness: arguments.brightness, speed: arguments.speed)
    }
}

@available(iOS 26.0, macOS 26.0, *)
struct MakeShowTool: Tool {
    let name = "make_show"
    let description = "Creates and saves a new light show from steps of colours. It does not start it."
    let hands: AssistantHands

    @Generable
    struct Arguments {
        @Guide(description: "A short name for the show, at most 30 characters")
        var name: String
        @Guide(description: "The steps, played in order and then repeated", .count(2...8))
        var steps: [Step]
    }

    @Generable
    struct Step {
        @Guide(description: "How long the step lasts, in seconds. Calm shows use 6 to 20.", .range(1...30))
        var seconds: Int
        @Guide(description: "How many of those seconds the lights take to glide to the colours. 0 is a hard cut.", .range(0...30))
        var fadeSeconds: Int
        @Guide(description: "One colour for all lights, or up to four that repeat along the lights", .count(1...4))
        var colors: [Shade]
    }

    @Generable
    struct Shade {
        @Guide(description: "Degrees on the colour wheel: 0 red, 30 orange, 55 yellow, 120 green, 180 cyan, 230 blue, 275 violet, 320 pink", .range(0...359))
        var hue: Int
        @Guide(description: "Colour strength in percent: 0 is white, 100 is the pure colour", .range(0...100))
        var saturation: Int
        @Guide(description: "Brightness in percent", .range(5...100))
        var brightness: Int
    }

    func call(arguments: Arguments) async throws -> String {
        let draft = ShowDraft(
            name: arguments.name,
            steps: arguments.steps.map { step in
                ShowDraft.Step(
                    seconds: step.seconds,
                    fadeSeconds: step.fadeSeconds,
                    colors: step.colors.map { ShowDraft.Shade(hue: $0.hue, saturation: $0.saturation, brightness: $0.brightness) }
                )
            }
        )
        return await hands.make(draft)
    }
}

#endif
