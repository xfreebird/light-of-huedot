import Foundation
import XCTest
@testable import LightOfDot

/// Something that answers like a Hue Bridge, on this machine only: HTTPS on 127.0.0.1 with a certificate
/// nobody signed, as a bridge has one. It is a few lines of Python, started for a test and stopped after it.
/// No test talks to a real bridge.
final class StandInBridge {
    let port: Int
    /// SHA-256 of its certificate, lowercase hex: what the app pins.
    let fingerprint: String

    private let folder: URL
    private let process: Process

    /// What it was asked so far, one line each, such as "GET /api/0/config".
    var requests: [String] {
        let log = (try? String(contentsOf: folder.appendingPathComponent("requests.log"), encoding: .utf8)) ?? ""
        return log.split(separator: "\n").map(String.init)
    }

    /// Starts one, with the id and the name it says it has. The tests that need it are skipped where Python
    /// or OpenSSL is not installed.
    init(id: String = "001788fffe000001", name: String = "Stand-in") throws {
        guard let python = Self.find("python3"), let openssl = Self.find("openssl") else {
            throw XCTSkip("the stand-in bridge needs python3 and openssl")
        }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lightofhuedot-bridge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let made = Process()
        made.executableURL = openssl
        made.arguments = [
            "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes", "-days", "2",
            "-subj", "/CN=\(id)", "-keyout", "key.pem", "-out", "cert.pem",
        ]
        made.currentDirectoryURL = folder
        made.standardOutput = FileHandle.nullDevice
        made.standardError = FileHandle.nullDevice
        try made.run()
        made.waitUntilExit()
        guard made.terminationStatus == 0 else {
            throw XCTSkip("openssl could not make a certificate")
        }

        // The certificate as the other side sees it: the bytes between the two marker lines.
        let pem = try String(contentsOf: folder.appendingPathComponent("cert.pem"), encoding: .utf8)
        let body = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        fingerprint = BridgeTrust.fingerprint(of: try XCTUnwrap(Data(base64Encoded: body)))

        try Self.script.write(to: folder.appendingPathComponent("bridge.py"), atomically: true, encoding: .utf8)
        process = Process()
        process.executableURL = python
        process.arguments = ["bridge.py", id.uppercased(), name]
        process.currentDirectoryURL = folder
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()

        // Its first line is the port it listens on.
        var line = Data()
        while let byte = try output.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte != Data([0x0a]) {
            line += byte
        }
        guard let port = Int(String(decoding: line, as: UTF8.self)) else {
            process.terminate()
            throw XCTSkip("the stand-in bridge did not start")
        }
        self.port = port
    }

    func stop() {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        try? FileManager.default.removeItem(at: folder)
    }

    static func find(_ name: String) -> URL? {
        for folder in (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin").split(separator: ":") {
            let url = URL(fileURLWithPath: String(folder)).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    private static let script = #"""
    import http.server, json, ssl, sys

    seen = open("requests.log", "a", buffering=1)


    class Bridge(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def answer(self):
            length = int(self.headers.get("Content-Length") or 0)
            body = self.rfile.read(length) if length else b""
            seen.write(f"{self.command} {self.path}\n")
            status = 200
            if self.path == "/api/0/config":
                reply = {"name": sys.argv[2], "bridgeid": sys.argv[1], "modelid": "BSB002", "apiversion": "1.60.0"}
            elif self.path == "/api" and self.command == "POST":
                reply = [{"success": {"username": "stand-in-key", "clientkey": "00"}}]
            elif self.path == "/echo":
                reply = {"key": self.headers.get("hue-application-key"), "body": body.decode()}
            elif self.path == "/missing":
                status, reply = 404, {"errors": [{"description": "Not Found"}]}
            else:
                reply = {"errors": [], "data": []}
            data = json.dumps(reply).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        do_GET = do_POST = do_PUT = answer

        def log_message(self, *args):
            pass


    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Bridge)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain("cert.pem", "key.pem")
    server.socket = context.wrap_socket(server.socket, server_side=True)
    print(server.server_address[1], flush=True)
    server.serve_forever()
    """#
}
