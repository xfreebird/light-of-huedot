import Foundation
import WatchConnectivity

/// The watch's way to the iPhone app. The real one is `WatchPhone`; debug builds have one that needs no
/// iPhone (WatchDemoPhone).
@MainActor
protocol WatchPhoneLink: AnyObject {
    /// Called with every state the iPhone sends on its own.
    var onState: ((WatchState) -> Void)? { get set }
    /// Called when the iPhone comes into reach or goes out of it.
    var onReachable: ((Bool) -> Void)? { get set }
    var isReachable: Bool { get }
    func start()
    /// Asks the iPhone app for something. Nil when it could not be asked or did not answer.
    func send(_ command: WatchCommand) async -> WatchReply?
}

/// The iPhone, over WatchConnectivity.
@MainActor
final class WatchPhone: NSObject, WatchPhoneLink {
    var onState: ((WatchState) -> Void)?
    var onReachable: ((Bool) -> Void)?
    private(set) var isReachable = false
    private let session = WCSession.default

    func start() {
        session.delegate = self
        session.activate()
    }

    func send(_ command: WatchCommand) async -> WatchReply? {
        guard session.activationState == .activated, session.isReachable else {
            sessionMoved()
            return nil
        }
        let message = command.dictionary
        let answer: [String: Any]? = await withCheckedContinuation { continuation in
            session.sendMessage(message) { reply in
                nonisolated(unsafe) let reply = reply
                continuation.resume(returning: reply)
            } errorHandler: { _ in
                continuation.resume(returning: nil)
            }
        }
        sessionMoved()
        return answer.flatMap(WatchReply.init(dictionary:))
    }

    /// Reads what the session knows now: whether the iPhone is in reach, and the last state it sent.
    private func sessionMoved(readContext: Bool = false) {
        let reachable = session.activationState == .activated && session.isReachable
        if reachable != isReachable {
            isReachable = reachable
            onReachable?(reachable)
        }
        if readContext, let state = WatchState(dictionary: session.receivedApplicationContext) {
            onState?(state)
        }
    }
}

/// WatchConnectivity calls from a queue of its own.
extension WatchPhone: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in sessionMoved(readContext: true) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in sessionMoved() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in sessionMoved(readContext: true) }
    }
}
