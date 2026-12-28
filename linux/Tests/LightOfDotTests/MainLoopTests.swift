import CSoup
import XCTest
@testable import LightOfDot

/// The shared parts of the app run on the main actor and wait with `Task.sleep`. In a GTK program GLib's
/// loop owns the main thread; this checks that such work is done there once the two are joined.
final class MainLoopTests: XCTestCase {
    @MainActor
    private final class Counter {
        var steps: [String] = []
    }

    func testMainActorWorkRunsInsideGLibsLoop() {
        XCTAssertTrue(Thread.isMainThread, "the test itself must be on the main thread for this to say anything")
        MainLoop.attachSwiftMainQueue()
        let loop = g_main_loop_new(nil, 0)
        let counter = MainActor.assumeIsolated { Counter() }

        Task { @MainActor in
            counter.steps.append(Thread.isMainThread ? "started on main" : "started elsewhere")
            try? await Task.sleep(for: .milliseconds(50))
            counter.steps.append(Thread.isMainThread ? "woke on main" : "woke elsewhere")
            // Work that comes back from another thread.
            let value = await Task.detached { 21 * 2 }.value
            counter.steps.append("got \(value)")
            DispatchQueue.main.async {
                MainActor.assumeIsolated { counter.steps.append("main queue") }
                g_main_loop_quit(loop)
            }
        }
        // Should the work never arrive, the test must still end.
        g_timeout_add(5_000, { data in
            g_main_loop_quit(OpaquePointer(data))
            return 0
        }, UnsafeMutableRawPointer(loop))
        g_main_loop_run(loop)

        let steps = MainActor.assumeIsolated { counter.steps }
        XCTAssertEqual(steps, ["started on main", "woke on main", "got 42", "main queue"])
    }
}
