import Foundation
import Observation

/// One paired bridge while the app runs. Each bridge is by itself (spec/bridges.md, section 3): it has its
/// own connection and its own queue of commands with the whole of a bridge's budget, and what is known
/// about it (whether it answers, its lights, its places) is known for it alone.
@MainActor
@Observable
final class BridgeLink: Identifiable {
    enum State: Equatable, Sendable {
        /// It is being asked for the first time since the app started; nothing is known yet.
        case asking
        /// It answers, and its lights and places are known.
        case reachable
        /// It does not answer. Trying again is the way out.
        case unreachable
        /// It refused the stored key, showed a different certificate, or the key is gone. Only pairing
        /// again helps.
        case needsPairing
    }

    /// Its address can change, and so can the name it gives itself.
    var bridge: PairedBridge
    var lights: [HueLight] = []
    /// Its places, each marked as this bridge's.
    var groups: [HueGroup] = []
    var state = State.asking
    /// What is wrong with it, in words for the person; nil when nothing is.
    var problem: String?
    var isRefreshing = false

    @ObservationIgnored private(set) var api: HueAPI?
    @ObservationIgnored private(set) var queue: CommandQueue?
    /// The app's scenes on this bridge, through which it carries a show on. Nil without a key.
    @ObservationIgnored private(set) var scenes: SceneKeeper?
    /// Commands that failed since the last one that arrived.
    @ObservationIgnored var consecutiveFailures = 0
    /// What is under way with this bridge about carrying shows on, one thing after the other: a place is
    /// never handed over and taken over at the same time.
    @ObservationIgnored let work = WorkLine()
    /// True from the moment the bridge is to be asked about the places it carries until it has answered.
    @ObservationIgnored var isTakingOver = false
    /// The bridge did not answer when it was asked about the places it carries: it is asked again then.
    @ObservationIgnored var askAgain: Task<Void, Never>?
    @ObservationIgnored var unanswered = 0
    /// Looks at the bridge's scenes every few seconds while the app plays here, to see whether another
    /// device has started a show on the same lights (spec/on-the-bridge.md, section 9).
    @ObservationIgnored var watch: Task<Void, Never>?
    /// The question for its lights and places that is under way.
    @ObservationIgnored var refreshing: Task<Void, Never>?

    nonisolated let id: String

    init(bridge: PairedBridge) {
        id = bridge.id
        self.bridge = bridge
    }

    /// Opens the connection. The queue stays when the bridge is only found at another address: what waits
    /// in it, and the shows that play through it, go on there.
    func open(_ http: any HueHTTP, key: String, groupInterval: TimeInterval) {
        let api = HueAPI(http: http, appKey: key)
        self.api = api
        let queue = queue ?? CommandQueue(groupInterval: groupInterval) { [weak self] command in
            guard let api = await self?.api else { throw HueError.unreachable("") }
            try await api.send(command)
        }
        self.queue = queue
        scenes = SceneKeeper(api: api, queue: queue, after: scenes)
    }
}

/// Pieces of work that are done one after the other.
@MainActor
final class WorkLine {
    private var last: Task<Void, Never>?

    @discardableResult
    func add(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = last
        let task = Task { @MainActor in
            await before?.value
            await work()
        }
        last = task
        return task
    }

    /// Waits until everything in line is done, what lines up meanwhile included.
    func settled() async {
        while let task = last {
            await task.value
            if task == last { return }
        }
    }
}

/// A bridge as Settings and the list of places show it: a paired one, or one of demo mode.
struct BridgeStatus: Equatable, Identifiable, Sendable {
    var id: String
    /// Its name as it is written: with the end of its id when another bridge has the same name.
    var name: String
    /// Nil for a bridge of demo mode, which is not there.
    var host: String?
    var state: BridgeLink.State
    /// How many of its lights can play a show; in demo mode, its dots.
    var lightCount: Int
    var isRefreshing: Bool
}

/// What is wrong with one bridge, for the home screen.
struct BridgeTrouble: Equatable, Identifiable, Sendable {
    /// The bridge's id.
    var id: String
    /// With several bridges the message names the bridge.
    var message: String
    /// Whether pairing it again is the way out; otherwise it is trying again.
    var needsPairing: Bool
    var isRefreshing: Bool
}

/// The bridges of demo mode, which are not there (spec/bridges.md, section 6). A person sees one, and
/// nothing names it; for checks and pictures there can be two.
enum DemoBridge: String, CaseIterable, Sendable {
    case first = "demo-bridge-1"
    case second = "demo-bridge-2"

    var name: String {
        switch self {
        case .first: L10n.demoBridgeFirst
        case .second: L10n.demoBridgeSecond
        }
    }

    /// As the search finds it. The address is one that is kept for examples, and leads nowhere.
    var discovered: DiscoveredBridge {
        DiscoveredBridge(id: rawValue, host: self == .first ? "192.0.2.10" : "192.0.2.11", name: name, modelID: nil)
    }

    var places: [DemoPlace] {
        switch self {
        case .first: [.room, .kitchen]
        case .second: [.bedroom]
        }
    }
}
