import Foundation

/// Decides which command may go out next. Pure state and arithmetic on a caller-supplied clock,
/// so the pacing rules can be tested without waiting.
struct CommandScheduler {
    enum Poll: Equatable {
        /// Send this command now.
        case send(HueCommand)
        /// Nothing may go out before this time.
        case wait(until: TimeInterval)
        /// Nothing to do until a command is submitted or one in flight completes.
        case idle
    }

    /// Minimum gap between any two sends.
    var lightInterval: TimeInterval = 0.125
    /// Minimum gap between two group sends.
    var groupInterval: TimeInterval = 1.0
    var maxInFlight = 3

    private(set) var pending: [HueCommand] = []
    private(set) var inFlight = 0
    private var nextSendAt: TimeInterval = 0
    private var nextGroupAt: TimeInterval = 0

    /// Queues a command. A second command for the same target is folded into the first,
    /// which keeps its place in line.
    mutating func submit(_ command: HueCommand) {
        if let index = pending.firstIndex(where: { $0.key == command.key }) {
            pending[index].update.merge(command.update)
            pending[index].then = command.then
        } else {
            pending.append(command)
        }
    }

    /// Takes the turn of a group command for a request that is not in this line: a request about a
    /// scene, which counts as one (spec/on-the-bridge.md, section 2). Nil when the turn is taken, and
    /// the request counts as on its way until `completed()`; otherwise the time to ask again.
    mutating func claimGroupTurn(now: TimeInterval) -> TimeInterval? {
        guard inFlight < maxInFlight else { return now + lightInterval }
        let free = max(nextSendAt, nextGroupAt)
        guard now >= free else { return free }
        inFlight += 1
        nextSendAt = now + lightInterval
        nextGroupAt = now + groupInterval
        return nil
    }

    mutating func poll(now: TimeInterval) -> Poll {
        guard !pending.isEmpty, inFlight < maxInFlight else { return .idle }
        if now < nextSendAt {
            return .wait(until: nextSendAt)
        }
        guard let index = pending.firstIndex(where: { !$0.isGroup || now >= nextGroupAt }) else {
            return .wait(until: nextGroupAt)
        }
        let command = pending.remove(at: index)
        inFlight += 1
        nextSendAt = now + lightInterval
        if command.isGroup {
            nextGroupAt = now + groupInterval
        }
        return .send(command)
    }

    mutating func completed() {
        inFlight = max(inFlight - 1, 0)
    }

    /// Holds everything back until `time`, for when the bridge says it is overloaded.
    mutating func backOff(until time: TimeInterval) {
        nextSendAt = max(nextSendAt, time)
    }

    mutating func clear() {
        pending.removeAll()
    }

    /// Drops the waiting commands for these targets (`HueCommand.key`). The commands for every other
    /// target stay, each in its place in line: a show that starts or stops in one place takes nothing
    /// from the shows in the others.
    mutating func drop(_ keys: Set<String>) {
        pending.removeAll { keys.contains($0.key) }
    }
}

/// Sends commands to the bridge no faster than it can pass them on to the lamps.
@MainActor
final class CommandQueue {
    typealias Sender = @Sendable (HueCommand) async throws -> Void

    var onSuccess: (() -> Void)?
    var onFailure: ((HueCommand, Error) -> Void)?

    private var scheduler = CommandScheduler()
    private let sender: Sender
    private let clock: () -> TimeInterval
    private var wake: Task<Void, Never>?
    /// The targets of the commands that are on their way to the bridge, with how many each.
    private var flying: [String: Int] = [:]
    /// How often what waited for a target was dropped, and how often everything was. A command's
    /// follow-up is for the lights as they were when it was sent: once a target's line was dropped,
    /// something else has taken the light, and the follow-up is no longer sent.
    private var drops: [String: Int] = [:]
    private var clears = 0

    /// `groupInterval` is the time between two group commands, scene requests among them: a second,
    /// unless a test has no time for that.
    init(
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, groupInterval: TimeInterval? = nil,
        sender: @escaping Sender
    ) {
        self.clock = clock
        self.sender = sender
        if let groupInterval {
            scheduler.groupInterval = groupInterval
        }
    }

    var pendingCount: Int { scheduler.pending.count }

    /// Nothing is waiting and nothing is on its way.
    var isIdle: Bool { scheduler.pending.isEmpty && scheduler.inFlight == 0 }

    /// Waits until everything submitted has been sent, but no longer than `seconds`.
    func settle(within seconds: TimeInterval) async {
        let deadline = clock() + seconds
        while !isIdle, clock() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func submit(_ command: HueCommand) {
        scheduler.submit(command)
        pump()
    }

    /// Drops everything that has not been sent yet.
    func clear() {
        scheduler.clear()
        clears += 1
        wake?.cancel()
        wake = nil
    }

    /// Drops what has not been sent yet for these targets only (see `CommandScheduler.drop`).
    func drop(_ keys: Set<String>) {
        scheduler.drop(keys)
        for key in keys {
            drops[key, default: 0] += 1
        }
        if scheduler.pending.isEmpty {
            wake?.cancel()
            wake = nil
        }
    }

    /// The targets of the commands that wait, in line.
    var pendingKeys: [String] { scheduler.pending.map(\.key) }

    /// Waits until no command for these targets is on its way to the bridge, but no longer than
    /// `seconds`. What still waits in line for them is for the caller to drop first.
    func quiet(_ keys: Set<String>, within seconds: TimeInterval) async {
        let deadline = clock() + seconds
        while keys.contains(where: { flying[$0] != nil }), clock() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Makes a request about a scene in the turn of a group command: one a second for the bridge, the
    /// shows' own group commands included (spec/on-the-bridge.md, section 2).
    func inGroupTurn<Result>(_ request: () async throws -> Result) async rethrows -> Result {
        while let time = scheduler.claimGroupTurn(now: clock()) {
            let wait = max(time - clock(), 0.005)
            try? await Task.sleep(for: .milliseconds(Int((wait * 1_000).rounded(.up))))
        }
        defer {
            scheduler.completed()
            pump()
        }
        return try await request()
    }

    private func pump() {
        while true {
            switch scheduler.poll(now: clock()) {
            case .idle:
                return
            case .wait(let time):
                scheduleWake(at: time)
                return
            case .send(let command):
                // The task keeps the queue alive until the command is through, so a restore
                // that was queued just before the app lets go of the bridge still completes.
                Task { await self.deliver(command) }
            }
        }
    }

    private func deliver(_ command: HueCommand) async {
        flying[command.key, default: 0] += 1
        let sentAt = (drops[command.key] ?? 0, clears)
        do {
            try await sender(command)
            onSuccess?()
        } catch {
            if let hueError = error as? HueError, hueError == .rateLimited {
                scheduler.backOff(until: clock() + 1)
            }
            onFailure?(command, error)
        }
        flying[command.key] = flying[command.key].flatMap { $0 > 1 ? $0 - 1 : nil }
        // What follows takes its place at the end of the line, whether or not the first part arrived:
        // a light that is to be off is switched off in any case. Unless the light has been taken by
        // something else since: its line was dropped, or a newer command waits for it.
        if let then = command.then, sentAt == (drops[command.key] ?? 0, clears),
           !scheduler.pending.contains(where: { $0.key == command.key }) {
            scheduler.submit(HueCommand(resource: command.resource, id: command.id, update: then))
        }
        scheduler.completed()
        pump()
    }

    private func scheduleWake(at time: TimeInterval) {
        wake?.cancel()
        let delay = max(time - clock(), 0)
        wake = Task {
            try? await Task.sleep(for: .milliseconds(Int((delay * 1_000).rounded(.up))))
            guard !Task.isCancelled else { return }
            self.wake = nil
            self.pump()
        }
    }
}
