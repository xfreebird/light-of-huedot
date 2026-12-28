import Foundation

/// A show as the assistant describes it, in whole numbers a language model gets right: degrees, percent
/// and seconds. `applied(to:)` turns it into a show the editor can open.
struct ShowDraft: Equatable, Sendable {
    struct Shade: Equatable, Sendable {
        /// Degrees on the colour wheel; 0 is red.
        var hue: Int
        /// Percent; 0 is white.
        var saturation: Int
        /// Percent.
        var brightness: Int
    }

    struct Step: Equatable, Sendable {
        var seconds: Int
        var fadeSeconds: Int
        var colors: [Shade]
    }

    var name: String
    var steps: [Step]

    /// `base` with this draft's name and steps, every value brought inside the editor's limits. A step
    /// lasts at least a second, so nothing the assistant makes can flicker.
    func applied(to base: CustomShow) -> CustomShow {
        var show = base
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            show.name = trimmed
        }
        show.steps = steps.map { step in
            let durationMs = Double(min(max(step.seconds, 1), 60)) * 1_000
            return TimelineStep(
                durationMs: durationMs,
                fadeMs: min(Double(max(step.fadeSeconds, 0)) * 1_000, durationMs),
                colors: step.colors.map { shade in
                    StepColor(
                        hue: Double(((shade.hue % 360) + 360) % 360) / 360,
                        saturation: Double(shade.saturation) / 100,
                        brightness: Double(shade.brightness) / 100
                    )
                }
            )
        }
        return show.sanitized
    }
}

/// What the assistant can do in the app. Every method answers with a short sentence meant for the
/// language model, saying what really happened, so that it cannot report something that did not.
@MainActor
final class AssistantHands {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    /// The shows the model may choose from, one a line: "id: Name. Tagline".
    var showList: String {
        (ShowCatalog.all + model.customShows.map(\.config))
            .map { "\($0.id): \($0.name). \($0.tagline)" }
            .joined(separator: "\n")
    }

    /// Starts a show. `brightness` is in percent; anything outside 10...100 keeps the show's own.
    func play(showID: String, brightness: Int) async -> String {
        guard let config = resolve(showID) else {
            return "Nothing was started: there is no show with the id \(showID). Use an id from the list."
        }
        if (10...100).contains(brightness) {
            _ = model.setBrightness(percent: brightness, showID: config.id)
        }
        switch await model.play(showID: config.id) {
        case .started(let name, let place?, let lights):
            return "Started \(name) in \(place) on \(lights) \(lights == 1 ? "light" : "lights")."
        case .started(let name, nil, _):
            return "Started \(name) on screen only, because the app is in demo mode."
        case .notConnected:
            return "Nothing was started: the app is not connected to a Hue Bridge."
        case .unreachable:
            return "Nothing was started: the Hue Bridge cannot be reached."
        case .noLights:
            return "Nothing was started: the chosen room has no lights."
        case .microphoneDenied:
            return "Nothing was started: \(config.name) needs the microphone, and the app is not allowed to use it. It can be allowed in the Settings app."
        default:
            return "Nothing was started: the show could not be played."
        }
    }

    func stop() async -> String {
        let names = await model.stopAndSettle()
        guard !names.isEmpty else { return "No show was playing." }
        return "Stopped \(names.joined(separator: " and ")) and put the lights back."
    }

    /// Changes the show that is playing. A value of 0 leaves that setting alone.
    func tune(brightness: Int, speed: Int) -> String {
        guard let show = model.leadingSession?.show else {
            return "No show is playing, so nothing was changed. Start one first."
        }
        let name = show.name
        // A show that follows sound has no pace to change.
        let noSpeed = speed > 0 && show.pattern == .sound
        var done: [String] = []
        if brightness > 0, let change = model.setBrightness(percent: brightness, showID: nil) {
            done.append("brightness \(change.percent) percent")
        }
        if speed > 0, !noSpeed, let change = model.setSpeed(percent: speed, showID: nil) {
            done.append("speed \(change.percent) percent")
        }
        let note = noSpeed ? " \(name) follows sound as fast as the lights allow, so it has no speed to change." : ""
        return (done.isEmpty ? "Nothing was changed." : "\(name) now plays at \(done.joined(separator: " and ")).") + note
    }

    /// Saves a new show made from `draft`. It is not started.
    func make(_ draft: ShowDraft) -> String {
        guard !draft.steps.isEmpty else {
            return "Nothing was saved: a show needs at least one step."
        }
        let saved = model.save(draft.applied(to: model.newCustomShow()))
        return "Saved a new show named \(saved.name) with the id \(saved.id). Call play_show with that id to start it."
    }

    /// The show an id from the model means. Models sometimes pass a name instead; that works too.
    func resolve(_ text: String) -> ShowConfig? {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = model.show(id: wanted) ?? model.show(id: wanted.lowercased()) {
            return exact
        }
        return ShowLibrary.matching(wanted, in: ShowCatalog.all + model.customShows.map(\.config)).first
    }
}
