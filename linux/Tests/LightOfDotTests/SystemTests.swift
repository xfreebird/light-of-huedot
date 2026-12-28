import XCTest
@testable import LightOfDot

/// Tests that use something of the desktop they run on. Each runs only when it is asked for, because a
/// build machine has neither a keyring nor sound, and because nobody's keyring or microphone is touched
/// without being asked:
///
///     LIGHTOFHUEDOT_TEST_KEYRING=1 swift test --filter SystemTests
///     LIGHTOFHUEDOT_TEST_SOUND_SOURCE=@DEFAULT_MONITOR@ swift test --filter SystemTests
final class SystemTests: XCTestCase {
    /// Writes one key of its own into the Secret Service, reads it back and takes it out again. The
    /// keyring has to be unlocked, or the desktop asks for its password.
    func testABridgeKeyIsKeptInTheSecretServiceAndTakenOutAgain() throws {
        guard ProcessInfo.processInfo.environment["LIGHTOFHUEDOT_TEST_KEYRING"] == "1" else {
            throw XCTSkip("set LIGHTOFHUEDOT_TEST_KEYRING=1 to write a test key into the Secret Service and remove it again")
        }
        let account = "test-\(UUID().uuidString.lowercased())"
        defer { KeychainStore.delete(account: account) }

        XCTAssertNil(KeychainStore.get(account: account))
        XCTAssertTrue(KeychainStore.set("first-key", account: account))
        XCTAssertEqual(KeychainStore.get(account: account), "first-key")
        // A new key for the same bridge takes the old one's place.
        XCTAssertTrue(KeychainStore.set("second-key", account: account))
        XCTAssertEqual(KeychainStore.get(account: account), "second-key")
        XCTAssertNil(KeychainStore.get(account: account + "-another"))

        KeychainStore.delete(account: account)
        XCTAssertNil(KeychainStore.get(account: account))
        // Taking out what is not there is not an error.
        KeychainStore.delete(account: account)
    }

    /// Opens the named source, listens for a moment and stops. The source should be one that hears nothing
    /// of a person, such as the monitor of the sound output: this is about the stream, not about the
    /// analysis, which the shared sound tests cover with made-up samples.
    func testAStreamFromTheSoundServerOpensDeliversAndCloses() async throws {
        guard let source = ProcessInfo.processInfo.environment["LIGHTOFHUEDOT_TEST_SOUND_SOURCE"], !source.isEmpty else {
            throw XCTSkip("set LIGHTOFHUEDOT_TEST_SOUND_SOURCE to the name of a PulseAudio source to listen to")
        }
        let listener = SoundListener(source: source)
        XCTAssertEqual(listener.reading(), .silent, "nothing is heard before it listens")
        let allowed = await listener.requestAccess()
        XCTAssertTrue(allowed, "the sound server did not open \(source)")

        listener.start()
        listener.start()
        try await Task.sleep(for: .milliseconds(700))
        let heard = listener.reading()
        XCTAssertTrue((0...1).contains(heard.level))
        XCTAssertTrue((0...1).contains(heard.clarity))
        let stillAllowed = await listener.requestAccess()
        XCTAssertTrue(stillAllowed)

        listener.stop()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(listener.reading(), .silent, "nothing is heard after it stopped")

        // A source that does not exist is not listened to, and says so.
        let missing = SoundListener(source: "no-such-source-\(UUID().uuidString)")
        let refused = await missing.requestAccess()
        XCTAssertFalse(refused)
    }
}
