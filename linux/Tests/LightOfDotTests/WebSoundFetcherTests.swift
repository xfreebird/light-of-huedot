import XCTest
@testable import LightOfDot

/// The one thing the app ever asks the website for: the sound of a community show (spec/community-sound.md,
/// section 4). Tried against a stand-in on this machine; no test asks the real website.
@MainActor
final class WebSoundFetcherTests: XCTestCase {
    private func failure(_ fetcher: WebSoundFetcher, _ url: URL, limit: Int = 100) async -> SoundFetchError? {
        do {
            _ = try await fetcher.fetch(url, limit: limit)
            return nil
        } catch {
            return error as? SoundFetchError
        }
    }

    func testItAsksTheWebsiteOverHTTPSAndNobodyElse() async throws {
        for text in [
            "http://xfreebird.github.io/light-of-huedot/sounds/a.mp3", "https://example.com/a.mp3",
            "https://xfreebird.github.io.example.com/a.mp3", "https://xfreebird.github.io:8443/a.mp3",
            "https://someone@xfreebird.github.io/a.mp3", "file:///etc/passwd",
        ] {
            let url = try XCTUnwrap(URL(string: text))
            XCTAssertFalse(WebSoundFetcher.isAllowed(url), text)
            let refused = await failure(WebSoundFetcher(), url)
            XCTAssertEqual(refused, .notAllowed, text)
        }
        XCTAssertTrue(WebSoundFetcher.isAllowed(try XCTUnwrap(URL(string: CommunitySound.address + "forest-walk.mp3"))))
        XCTAssertEqual(URL(string: CommunitySound.address)?.host, WebSoundFetcher.host)
    }

    func testAFileComesAsItIsAndTheSameFewHeadersGoAlong() async throws {
        let site = try StandInSite()
        defer { site.stop() }
        let fetcher = WebSoundFetcher(site: site.site)
        let data = try await fetcher.fetch(site.url("/good"), limit: 3_000)
        XCTAssertEqual(data, Data((0..<3_000).map { UInt8($0 % 251) }))
        // A cookie the website sets is not sent back, and nothing says who asks.
        _ = try await fetcher.fetch(site.url("/good"), limit: 3_000)
        let asked = site.requests
        XCTAssertEqual(asked.count, 2)
        for request in asked {
            let names = Set(request.keys.map { $0.lowercased() })
            XCTAssertTrue(names.isSubset(of: ["path", "host", "user-agent", "accept", "accept-language", "connection"]), "\(names)")
            XCTAssertEqual(request["User-Agent"], "LightOfHuedot")
            XCTAssertEqual(request["Accept-Language"], "en")
        }
    }

    func testNoByteMoreThanWasPromisedIsTaken() async throws {
        let site = try StandInSite()
        defer { site.stop() }
        let fetcher = WebSoundFetcher(site: site.site)
        let said = await failure(fetcher, site.url("/good"), limit: 2_999)
        XCTAssertEqual(said, .tooLarge, "the answer says how much is coming")
        // It does not say it and goes on for ever.
        let unsaid = await failure(fetcher, site.url("/endless"), limit: 100_000)
        XCTAssertEqual(unsaid, .tooLarge)
    }

    func testItIsSentOnWithinTheWebsiteOnly() async throws {
        let site = try StandInSite()
        defer { site.stop() }
        let fetcher = WebSoundFetcher(site: site.site)
        let moved = try await fetcher.fetch(site.url("/moved"), limit: 3_000)
        XCTAssertEqual(moved.count, 3_000)
        let elsewhere = await failure(fetcher, site.url("/elsewhere"))
        XCTAssertEqual(elsewhere, .notAllowed)
        let unsafe = await failure(fetcher, site.url("/unsafe"))
        XCTAssertEqual(unsafe, .notAllowed)
        let circle = await failure(fetcher, site.url("/circle"))
        XCTAssertEqual(circle, .notFound, "it does not go round for ever")
    }

    func testWhatIsNotTheFileIsAnError() async throws {
        let site = try StandInSite()
        let fetcher = WebSoundFetcher(site: site.site)
        let missing = await failure(fetcher, site.url("/nothing-here"))
        XCTAssertEqual(missing, .notFound)
        // The computer does not know who signed the certificate.
        var stranger = site.site
        stranger.trusted = nil
        let untrusted = await failure(WebSoundFetcher(site: stranger), site.url("/good"), limit: 3_000)
        XCTAssertEqual(untrusted, .unreachable)
        // It takes the connection and then says nothing.
        var impatient = site.site
        impatient.patience = 0.5
        let slow = await failure(WebSoundFetcher(site: impatient), site.url("/slow"))
        XCTAssertEqual(slow, .unreachable)
        let url = site.url("/good")
        site.stop()
        let offline = await failure(fetcher, url)
        XCTAssertEqual(offline, .unreachable)
    }

    func testAFetchThatIsCancelledEnds() async throws {
        let site = try StandInSite()
        defer { site.stop() }
        let fetcher = WebSoundFetcher(site: site.site)
        let url = site.url("/slow")
        let task = Task { await self.failure(fetcher, url) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        let ended = await task.value
        XCTAssertEqual(ended, .unreachable)
    }
}

/// Something that answers like the website, on this machine only: HTTPS on "localhost" with a certificate made
/// for the test.
private final class StandInSite {
    let site: WebSoundFetcher.Site
    private let folder: URL
    private let process: Process

    func url(_ path: String) -> URL {
        URL(string: "https://localhost:\(site.port!)\(path)")!
    }

    var requests: [[String: String]] {
        let log = (try? String(contentsOf: folder.appendingPathComponent("requests.log"), encoding: .utf8)) ?? ""
        return log.split(separator: "\n").compactMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
    }

    init() throws {
        guard let python = StandInBridge.find("python3"), let openssl = StandInBridge.find("openssl") else {
            throw XCTSkip("the stand-in website needs python3 and openssl")
        }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lightofhuedot-site-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = Process()
        made.executableURL = openssl
        made.arguments = [
            "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes", "-days", "2",
            "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost", "-keyout", "key.pem", "-out", "cert.pem",
        ]
        made.currentDirectoryURL = folder
        made.standardOutput = FileHandle.nullDevice
        made.standardError = FileHandle.nullDevice
        try made.run()
        made.waitUntilExit()
        guard made.terminationStatus == 0 else { throw XCTSkip("openssl could not make a certificate") }

        try Self.script.write(to: folder.appendingPathComponent("site.py"), atomically: true, encoding: .utf8)
        process = Process()
        process.executableURL = python
        // -I: nothing is loaded from the folder it runs in.
        process.arguments = ["-I", "site.py"]
        process.currentDirectoryURL = folder
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        var line = Data()
        while let byte = try output.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte != Data([0x0a]) {
            line += byte
        }
        guard let port = Int(String(decoding: line, as: UTF8.self)) else {
            process.terminate()
            throw XCTSkip("the stand-in website did not start")
        }
        site = WebSoundFetcher.Site(host: "localhost", port: port, trusted: folder.appendingPathComponent("cert.pem").path)
    }

    func stop() {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        try? FileManager.default.removeItem(at: folder)
    }

    private static let script = #"""
    import http.server, json, ssl, time

    seen = open("requests.log", "a", buffering=1)


    class Site(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def do_GET(self):
            seen.write(json.dumps({"path": self.path, **dict(self.headers.items())}) + "\n")
            here = f"https://localhost:{self.server.server_address[1]}"
            leads = {"/moved": "/good", "/elsewhere": "https://example.com/good", "/circle": here + "/circle",
                     "/unsafe": here.replace("https", "http") + "/good"}
            if self.path in leads:
                self.send_response(302)
                self.send_header("Location", leads[self.path])
                self.send_header("Content-Length", "0")
                self.end_headers()
            elif self.path == "/good":
                data = bytes(i % 251 for i in range(3000))
                self.send_response(200)
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Set-Cookie", "who=you; Path=/")
                self.end_headers()
                self.wfile.write(data)
            elif self.path == "/endless":
                self.send_response(200)
                self.send_header("Connection", "close")
                self.end_headers()
                try:
                    while True:
                        self.wfile.write(bytes(10000))
                except OSError:
                    pass
            elif self.path == "/slow":
                time.sleep(20)
            else:
                self.send_error(404)

        def log_message(self, *args):
            pass


    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site)
    server.daemon_threads = True
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain("cert.pem", "key.pem")
    server.socket = context.wrap_socket(server.socket, server_side=True)
    print(server.server_address[1], flush=True)
    server.serve_forever()
    """#
}
