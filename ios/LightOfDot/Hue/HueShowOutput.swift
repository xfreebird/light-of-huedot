import Foundation

/// Turns rendered show frames into bridge commands for one set of target lights.
///
/// Every attribute in a command becomes its own radio message to the lamp, so this remembers
/// what each light was last told and sends only what actually changed.
@MainActor
final class HueShowOutput: ShowOutput {
    private struct Sent {
        var on: Bool?
        var brightness: Double?
        var xy: XYPoint?
        var mirek: Int?
    }

    let lights: [HueLight]
    let groupedLightID: String?
    private let submit: (HueCommand) -> Void
    private var sent: [String: Sent] = [:]
    /// What the show last told each light, sent or not, and when.
    private var told: [String: (command: DotCommand, at: TimeInterval)] = [:]
    private let clock: () -> TimeInterval
    /// The shortest fade of a state that is told again.
    static let repeatMs = 400.0
    /// The lights that may still drift through the colours of a scene, by id. Only a command to the
    /// light itself ends that; a command to its group does not (spec/on-the-bridge.md, section 8). So
    /// until every one of them was told something directly, a change for all lights goes to each light
    /// by itself.
    private var drifting: Set<String>

    /// `stillingDrift` when the lights may be drifting as the show starts: the bridge carried a show
    /// on in this place, or another device's show is there.
    init(
        lights: [HueLight], groupedLightID: String?, stillingDrift: Bool = false,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, submit: @escaping (HueCommand) -> Void
    ) {
        self.clock = clock
        self.lights = lights
        self.groupedLightID = groupedLightID
        self.submit = submit
        drifting = stillingDrift ? Set(lights.map(\.id)) : []
    }

    convenience init(lights: [HueLight], groupedLightID: String?, stillingDrift: Bool = false, queue: CommandQueue) {
        self.init(lights: lights, groupedLightID: groupedLightID, stillingDrift: stillingDrift, submit: { queue.submit($0) })
    }

    func apply(_ frame: RenderedFrame) {
        let now = clock()
        for (index, light) in lights.enumerated() {
            if let command = frame.dots[index] ?? frame.all {
                told[light.id] = (command, now)
            }
        }
        if let all = frame.all {
            if let groupedLightID, lights.count > 1, drifting.isEmpty {
                sendGroup(all, id: groupedLightID)
            } else {
                for light in lights {
                    send(all, to: light)
                }
            }
        }
        for index in frame.dots.keys.sorted() where lights.indices.contains(index) {
            if let command = frame.dots[index] {
                send(command, to: lights[index])
            }
        }
    }

    /// Tells every light again, by itself and complete, what the show last told it, over what is left of the
    /// fade. A device that played here before may have sent a last colour after this show had begun
    /// (spec/on-the-bridge.md, section 9).
    func tellAgain() {
        let now = clock()
        for light in lights {
            guard let last = told[light.id] else { continue }
            let left = last.command.transitionMs - (now - last.at) * 1_000
            sent[light.id] = nil
            send(DotCommand(last.command.state.color, last.command.state.brightness, transitionMs: max(left, Self.repeatMs)), to: light)
        }
    }

    /// Whether `command` is for one of this output's lights or for its group.
    func owns(_ command: HueCommand) -> Bool {
        command.isGroup ? command.id == groupedLightID : lights.contains { $0.id == command.id }
    }

    /// Call when a command did not reach the bridge, so the next one for that target is complete again.
    /// A command for a light or a group of another place changes nothing here.
    func forget(_ command: HueCommand) {
        guard owns(command) else { return }
        if command.isGroup {
            sent.removeAll()
        } else {
            sent[command.id] = nil
        }
    }

    static func percent(_ brightness: Double) -> Double {
        (min(max(brightness * 100, 1), 100) * 10).rounded() / 10
    }

    private func send(_ command: DotCommand, to light: HueLight) {
        let known = sent[light.id] ?? Sent()
        var next = known
        var update = LightUpdate()

        if !command.state.isOn {
            guard known.on != false else { return }
            update.on = false
            // A lamp that was switched off gets its full state again when it comes back.
            next = Sent(on: false)
        } else {
            if known.on != true {
                update.on = true
                next.on = true
            }
            let percent = Self.percent(command.state.brightness)
            if known.brightness.map({ abs($0 - percent) >= 0.5 }) ?? true {
                update.brightness = percent
                next.brightness = percent
            }
            if light.supportsColor {
                let xy = command.state.color.xy
                if known.xy.map({ abs($0.x - xy.x) >= 0.002 || abs($0.y - xy.y) >= 0.002 }) ?? true {
                    update.xy = xy
                    next.xy = xy
                }
            } else if light.supportsColorTemperature {
                let mirek = command.state.color.mirek(min: light.mirekMin, max: light.mirekMax)
                if known.mirek != mirek {
                    update.mirek = mirek
                    next.mirek = mirek
                }
            }
        }

        guard update.hasChanges else { return }
        update.durationMs = Int(command.transitionMs.rounded())
        sent[light.id] = next
        drifting.remove(light.id)
        submit(HueCommand(resource: .light, id: light.id, update: update))
    }

    private func sendGroup(_ command: DotCommand, id: String) {
        var update = LightUpdate(durationMs: Int(command.transitionMs.rounded()))
        if command.state.isOn {
            let percent = Self.percent(command.state.brightness)
            let xy = command.state.color.xy
            if lights.contains(where: { sent[$0.id]?.on != true }) {
                update.on = true
            }
            update.brightness = percent
            if lights.contains(where: \.supportsColor) {
                update.xy = xy
            }
            for light in lights {
                // A group command carries no colour temperature, so white-only lamps get theirs next time.
                sent[light.id] = Sent(on: true, brightness: percent, xy: light.supportsColor ? xy : nil, mirek: nil)
            }
        } else {
            update.on = false
            for light in lights {
                sent[light.id] = Sent(on: false)
            }
        }
        submit(HueCommand(resource: .groupedLight, id: id, update: update))
    }
}
