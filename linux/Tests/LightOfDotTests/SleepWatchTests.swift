import CSoup
import XCTest
@testable import LightOfDot

/// The computer's going to sleep, against a stand-in for systemd's logind on a bus of its own: nothing here
/// speaks to the computer's real one, and nothing goes to sleep.
@MainActor
final class SleepWatchTests: XCTestCase {
    func testTheComputerWaitsWhileAShowPlaysAndUntilItIsHandedOver() async throws {
        let logind = try StandInLogind()
        defer { logind.stop() }
        let watch = SleepWatch(reason: "Now playing")
        XCTAssertFalse(watch.isHeld)

        // Nothing plays: the computer is not asked to wait.
        try await turnMainLoop(seconds: 0.3)
        XCTAssertEqual(logind.log, [])

        watch.holds = true
        try await turnMainLoop { watch.isHeld }
        XCTAssertEqual(logind.log, ["inhibit sleep|Light of Huedot|Now playing|delay"])

        // It is about to sleep: the wait ends when the app has done what it has to do.
        var isHandedOver = false
        watch.onSleep = {
            try? await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(watch.isHeld, "not before")
            isHandedOver = true
        }
        var wakes = 0
        watch.onWake = { wakes += 1 }
        logind.tell(sleeps: true)
        try await turnMainLoop { isHandedOver && !watch.isHeld }
        try await turnMainLoop { logind.log.last == "released" }
        XCTAssertEqual(wakes, 0)

        // Awake again, it is ready for the next time.
        logind.tell(sleeps: false)
        try await turnMainLoop { watch.isHeld }
        XCTAssertEqual(wakes, 1)
        XCTAssertEqual(logind.log.count, 3)

        // The show ends.
        watch.holds = false
        XCTAssertFalse(watch.isHeld)
        try await turnMainLoop { logind.log.count == 4 }
        XCTAssertEqual(logind.log.last, "released")
    }

    /// GLib's loop, which has the bus, runs only when somebody turns it; in the app GTK does.
    private func turnMainLoop(seconds: Double = 10, until isTrue: (() -> Bool)? = nil) async throws {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while isTrue?() != true {
            guard Date() < deadline else {
                if isTrue != nil { XCTFail("waited in vain") }
                return
            }
            while g_main_context_iteration(nil, 0) != 0 {}
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// A bus with a few lines of Python on it that answer as logind does.
private final class StandInLogind {
    private let folder: URL
    private let bus = Process()
    private let logind = Process()
    private let commands = Pipe()

    var log: [String] {
        let text = (try? String(contentsOf: folder.appendingPathComponent("log"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    init() throws {
        guard let daemon = StandInBridge.find("dbus-daemon"), let python = StandInBridge.find("python3") else {
            throw XCTSkip("the stand-in for logind needs dbus-daemon and python3")
        }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("logind-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        bus.executableURL = daemon
        bus.arguments = ["--session", "--nofork", "--print-address=1"]
        let address = Pipe()
        bus.standardOutput = address
        bus.standardError = FileHandle.nullDevice
        try bus.run()
        setenv("DBUS_SYSTEM_BUS_ADDRESS", Self.line(from: address), 1)

        try Self.script.write(to: folder.appendingPathComponent("logind.py"), atomically: true, encoding: .utf8)
        logind.executableURL = python
        logind.arguments = ["-I", "logind.py"]
        logind.currentDirectoryURL = folder
        logind.standardInput = commands
        logind.standardError = FileHandle.nullDevice
        let ready = Pipe()
        logind.standardOutput = ready
        try logind.run()
        guard Self.line(from: ready) == "ready" else {
            stop()
            throw XCTSkip("the stand-in for logind needs Python's GObject bindings")
        }
    }

    func tell(sleeps: Bool) {
        commands.fileHandleForWriting.write(Data((sleeps ? "sleep\n" : "wake\n").utf8))
    }

    func stop() {
        for process in [logind, bus] where process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        unsetenv("DBUS_SYSTEM_BUS_ADDRESS")
        try? FileManager.default.removeItem(at: folder)
    }

    private static func line(from pipe: Pipe) -> String {
        var line = Data()
        while let byte = try? pipe.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte != Data([0x0a]) {
            line += byte
        }
        return String(decoding: line, as: UTF8.self)
    }

    private static let script = #"""
    import os, sys
    from gi.repository import Gio, GLib

    seen = open("log", "a", buffering=1)
    PATH, NAME = "/org/freedesktop/login1", "org.freedesktop.login1.Manager"
    interface = Gio.DBusNodeInfo.new_for_xml(f"""<node><interface name="{NAME}">
      <method name="Inhibit"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/>
      <arg type="s" direction="in"/><arg type="h" direction="out"/></method>
      <signal name="PrepareForSleep"><arg type="b"/></signal></interface></node>""").interfaces[0]
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM)


    def released(descriptor, condition):
        seen.write("released\n")
        os.close(descriptor)
        return False


    def call(connection, sender, path, name, method, values, invocation):
        seen.write("inhibit " + "|".join(values.unpack()) + "\n")
        ours, theirs = os.pipe()
        files = Gio.UnixFDList()
        index = files.append(theirs)
        os.close(theirs)
        GLib.io_add_watch(ours, GLib.IO_HUP, released)
        invocation.return_value_with_unix_fd_list(GLib.Variant("(h)", (index,)), files)


    def told(*_):
        line = sys.stdin.readline().strip()
        if line:
            bus.emit_signal(None, PATH, NAME, "PrepareForSleep", GLib.Variant("(b)", (line == "sleep",)))
        return bool(line)


    bus.register_object(PATH, interface, call)
    GLib.io_add_watch(0, GLib.IO_IN, told)
    Gio.bus_own_name_on_connection(bus, "org.freedesktop.login1", 0, lambda *_: print("ready", flush=True), None)
    GLib.MainLoop().run()
    """#
}
