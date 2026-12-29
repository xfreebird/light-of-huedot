import CHuedot
import Foundation

/// The computer's going to sleep and waking, as systemd's logind tells it. While `holds` is true the computer
/// waits a moment with sleeping, so that there is time to hand the shows over to the Hue Bridge
/// (spec/on-the-bridge.md, section 4).
@MainActor
final class SleepWatch {
    /// logind waits five seconds unless the computer is set up otherwise; this leaves room to say "ready".
    nonisolated static let mostSeconds: TimeInterval = 4.5

    /// The computer is about to sleep. It does once this has returned, or when it has waited long enough.
    var onSleep: () async -> Void = {}
    var onWake: () -> Void = {}

    private var watch: OpaquePointer?
    private var isAsleep = false

    /// - Parameter reason: what the computer lists the wait with, beside the app's name.
    init(reason: String) {
        self.reason = reason
        watch = huedot_sleep_new({ sleeps, data in
            guard let data else { return }
            let watch = Unmanaged<SleepWatch>.fromOpaque(data).takeUnretainedValue()
            MainActor.assumeIsolated { watch.told(sleeps) }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit {
        if let watch { huedot_sleep_free(watch) }
    }

    private let reason: String

    /// Whether the computer is to wait for the app before it sleeps.
    var holds = false {
        didSet { sync() }
    }

    /// Whether the computer has agreed to that. It takes a moment.
    var isHeld: Bool {
        watch.map { huedot_sleep_is_held($0) } ?? false
    }

    private func sync() {
        guard let watch, !isAsleep else { return }
        huedot_sleep_hold(watch, holds, "Light of Huedot", reason)
    }

    private func told(_ sleeps: Bool) {
        isAsleep = sleeps
        if sleeps {
            Task {
                await onSleep()
                // Awake again already, when that took longer than the computer waited.
                if isAsleep, let watch { huedot_sleep_hold(watch, false, nil, nil) }
            }
        } else {
            onWake()
            sync()
        }
    }
}
