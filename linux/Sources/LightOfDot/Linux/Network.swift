import CSoup
import Foundation

/// The one thread the app's HTTPS runs on, with a GLib main loop of its own. libsoup wants a session used
/// from the thread that made it, and the callers are Swift tasks on whatever thread they happen to be; they
/// hand their request over to this thread and are woken with the answer.
final class NetworkLoop: @unchecked Sendable {
    static let shared = NetworkLoop()

    let context: OpaquePointer

    private init() {
        context = g_main_context_new()
        let context = self.context
        let thread = Thread {
            g_main_context_push_thread_default(context)
            g_main_loop_run(g_main_loop_new(context, 0))
        }
        thread.name = "lightofhuedot-network"
        thread.start()
    }

    /// Runs `work` on the network thread, after whatever was handed over before it.
    func run(_ work: @escaping () -> Void) {
        let box = Unmanaged.passRetained(Work(work)).toOpaque()
        g_main_context_invoke_full(context, G_PRIORITY_DEFAULT, { data in
            if let data {
                Unmanaged<Work>.fromOpaque(data).takeRetainedValue().body()
            }
            return 0
        }, box, nil)
    }

    private final class Work {
        let body: () -> Void
        init(_ body: @escaping () -> Void) { self.body = body }
    }
}

/// Why a request got no answer.
enum NetworkFailure: Error, Equatable {
    /// The address could not be made into a URL.
    case invalidAddress
    case timedOut
    /// The other side showed a certificate that `BridgeTrust` does not accept.
    case refusedCertificate
    /// The task that asked was cancelled.
    case cancelled
    /// Anything else, in the system's own words.
    case failed(String)
}

/// Decides whether the certificate a bridge presents is acceptable.
///
/// A Hue Bridge's certificate is issued by the manufacturer's private authority for the bridge's id, and the
/// app connects by IP address, so the usual checks cannot pass. Instead the certificate is pinned: while
/// pairing (`pinned` is nil) whatever the bridge presents is recorded, and stored once the person has
/// pressed the bridge's button; from then on only that exact certificate is accepted.
final class BridgeTrust: @unchecked Sendable {
    private let pinned: String?
    private let lock = NSLock()
    private var lastObserved: String?
    private var mismatch = false

    init(pinned: String?) {
        self.pinned = pinned?.lowercased()
    }

    /// SHA-256 of the certificate most recently presented, as lowercase hex.
    var observed: String? {
        lock.withLock { lastObserved }
    }

    /// Reports, once, whether the last refused connection was refused because of the pin.
    func takeMismatch() -> Bool {
        lock.withLock {
            let value = mismatch
            mismatch = false
            return value
        }
    }

    /// Looks at the certificate the other side presented, as DER, and says whether the connection may go
    /// on. No certificate at all is refused.
    func accepts(der: UnsafeBufferPointer<UInt8>?) -> Bool {
        guard let der, !der.isEmpty else {
            lock.withLock { mismatch = pinned != nil }
            return false
        }
        let fingerprint = Self.fingerprint(of: der)
        return lock.withLock {
            lastObserved = fingerprint
            let matches = pinned == nil || pinned == fingerprint
            if !matches {
                mismatch = true
            }
            return matches
        }
    }

    static func fingerprint(of der: UnsafeBufferPointer<UInt8>) -> String {
        guard let text = g_compute_checksum_for_data(G_CHECKSUM_SHA256, der.baseAddress, gsize(der.count)) else { return "" }
        defer { g_free(text) }
        return String(cString: text).lowercased()
    }

    static func fingerprint(of der: Data) -> String {
        [UInt8](der).withUnsafeBufferPointer(fingerprint(of:))
    }
}

/// HTTPS requests over libsoup. Connections are kept between requests, so a show's commands do not each
/// pay for a new one.
///
/// With a `BridgeTrust` the usual checks of the certificate do not count; the trust alone decides, and it
/// is asked before anything is sent: once while the connection is being made, and again just before every
/// request goes out, which also covers a certificate the system itself would have let through.
final class HTTPSClient: @unchecked Sendable {
    private let trust: BridgeTrust?
    private let checksAtHandshake: Bool
    /// Made and used on the network thread only.
    private var session: UnsafeMutablePointer<SoupSession>?

    /// - Parameter checksAtHandshake: false only in tests, to see that the second check alone holds.
    init(trust: BridgeTrust?, checksAtHandshake: Bool = true) {
        self.trust = trust
        self.checksAtHandshake = checksAtHandshake
    }

    deinit {
        if let session {
            NetworkLoop.shared.run {
                soup_session_abort(session)
                g_object_unref(session)
            }
        }
    }

    func send(
        method: String,
        url: String,
        headers: [String: String],
        body: Data?,
        timeout: TimeInterval
    ) async throws -> (status: Int, data: Data) {
        let request = Pending(method: method, url: url, headers: headers, body: body, timeout: timeout)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.continuation = continuation
                NetworkLoop.shared.run { self.start(request) }
            }
        } onCancel: {
            request.stop(.cancelled)
        }
    }

    // MARK: - On the network thread

    private func start(_ request: Pending) {
        if session == nil {
            session = huedot_soup_session_new(5, 4)
        }
        guard let session, let message = soup_message_new(request.method, request.url) else {
            request.finish(.failure(NetworkFailure.invalidAddress))
            return
        }
        request.message = message

        let wire = soup_message_get_request_headers(message)
        for (name, value) in request.headers {
            soup_message_headers_replace(wire, name, value)
        }
        if let body = request.body {
            let bytes = body.withUnsafeBytes { g_bytes_new($0.baseAddress, gsize($0.count)) }
            soup_message_set_request_body_from_bytes(message, "application/json", bytes)
            g_bytes_unref(bytes)
        }

        if let trust {
            let check = Check(trust: trust, request: request, atHandshake: checksAtHandshake)
            // While the connection is made: libsoup asks when the usual checks have failed, as they always
            // do for a bridge. False ends the connection there.
            let atHandshake: @convention(c) (OpaquePointer?, UnsafeMutablePointer<GTlsCertificate>?, GTlsCertificateFlags, gpointer?) -> gboolean = { _, certificate, _, data in
                guard let data else { return 0 }
                let check = Unmanaged<Check>.fromOpaque(data).takeUnretainedValue()
                guard check.atHandshake else { return 1 }
                return check.accepts(certificate) ? 1 : 0
            }
            g_signal_connect_data(
                UnsafeMutableRawPointer(message), "accept-certificate", unsafeBitCast(atHandshake, to: GCallback.self),
                Unmanaged.passRetained(check).toOpaque(), { data, _ in
                    if let data { Unmanaged<Check>.fromOpaque(data).release() }
                }, GConnectFlags(rawValue: 0)
            )
            // Just before the request is written, on a new connection and on one kept from before.
            let beforeSending: @convention(c) (OpaquePointer?, gpointer?) -> Void = { message, data in
                guard let message, let data else { return }
                let check = Unmanaged<Check>.fromOpaque(data).takeUnretainedValue()
                if !check.accepts(soup_message_get_tls_peer_certificate(message)) {
                    check.request?.stop(.refused)
                }
            }
            g_signal_connect_data(
                UnsafeMutableRawPointer(message), "starting", unsafeBitCast(beforeSending, to: GCallback.self),
                Unmanaged.passRetained(check).toOpaque(), { data, _ in
                    if let data { Unmanaged<Check>.fromOpaque(data).release() }
                }, GConnectFlags(rawValue: 0)
            )
        }

        // The whole request has this long: a bridge that takes the connection and then says nothing must
        // not hold a show up.
        if let timer = g_timeout_source_new(guint(max(request.timeout, 0.1) * 1_000)) {
            g_source_set_callback(timer, { data in
                if let data {
                    Unmanaged<Pending>.fromOpaque(data).takeUnretainedValue().stop(.timedOut)
                }
                return 0
            }, Unmanaged.passUnretained(request).toOpaque(), nil)
            g_source_attach(timer, NetworkLoop.shared.context)
            request.timer = timer
        }

        request.client = self
        soup_session_send_and_read_async(session, message, G_PRIORITY_DEFAULT, request.cancellable, { _, result, data in
            guard let data else { return }
            let request = Unmanaged<Pending>.fromOpaque(data).takeRetainedValue()
            request.client?.completed(request, result)
        }, Unmanaged.passRetained(request).toOpaque())
    }

    private func completed(_ request: Pending, _ result: OpaquePointer?) {
        defer {
            if let message = request.message {
                request.message = nil
                g_object_unref(UnsafeMutableRawPointer(message))
            }
            request.client = nil
        }
        var error: UnsafeMutablePointer<GError>?
        let bytes = soup_session_send_and_read_finish(session, result, &error)
        if let error {
            let text = error.pointee.message.map { String(cString: $0) } ?? ""
            g_error_free(error)
            if let bytes { g_bytes_unref(bytes) }
            switch request.stopped {
            case .timedOut: request.finish(.failure(NetworkFailure.timedOut))
            case .refused: request.finish(.failure(NetworkFailure.refusedCertificate))
            case .cancelled: request.finish(.failure(NetworkFailure.cancelled))
            case nil:
                // A certificate refused while the connection was made comes back as an error of the connection.
                let refused = trust?.takeMismatch() ?? false
                request.finish(.failure(refused ? NetworkFailure.refusedCertificate : NetworkFailure.failed(text)))
            }
            return
        }
        var size: gsize = 0
        var data = Data()
        if let bytes {
            if let start = g_bytes_get_data(bytes, &size), size > 0 {
                data = Data(bytes: start, count: Int(size))
            }
            g_bytes_unref(bytes)
        }
        let status = request.message.map { Int(soup_message_get_status($0).rawValue) } ?? 0
        request.finish(.success((status, data)))
    }

    /// What the two certificate checks of one request share.
    private final class Check {
        let trust: BridgeTrust
        weak var request: Pending?
        let atHandshake: Bool

        init(trust: BridgeTrust, request: Pending, atHandshake: Bool) {
            self.trust = trust
            self.request = request
            self.atHandshake = atHandshake
        }

        func accepts(_ certificate: UnsafeMutablePointer<GTlsCertificate>?) -> Bool {
            guard let der = huedot_certificate_der(certificate) else {
                return trust.accepts(der: nil)
            }
            defer { g_byte_array_unref(der) }
            return trust.accepts(der: UnsafeBufferPointer(start: der.pointee.data, count: Int(der.pointee.len)))
        }
    }
}

/// One request and the task that waits for it.
private final class Pending: @unchecked Sendable {
    enum Stop {
        case timedOut, refused, cancelled
    }

    let method: String
    let url: String
    let headers: [String: String]
    let body: Data?
    let timeout: TimeInterval
    let cancellable: UnsafeMutablePointer<GCancellable> = g_cancellable_new()

    var continuation: CheckedContinuation<(status: Int, data: Data), Error>?
    // The three below belong to the network thread.
    var message: OpaquePointer?
    var timer: UnsafeMutablePointer<GSource>?
    var client: HTTPSClient?

    private let lock = NSLock()
    private var reason: Stop?

    init(method: String, url: String, headers: [String: String], body: Data?, timeout: TimeInterval) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }

    deinit {
        g_object_unref(cancellable)
    }

    /// Why the request was stopped, if it was. The first reason stays.
    var stopped: Stop? {
        lock.withLock { reason }
    }

    /// Ends the request without an answer. Safe from any thread.
    func stop(_ why: Stop) {
        lock.withLock {
            if reason == nil {
                reason = why
            }
        }
        g_cancellable_cancel(cancellable)
    }

    func finish(_ result: Result<(status: Int, data: Data), Error>) {
        if let timer {
            g_source_destroy(timer)
            g_source_unref(timer)
            self.timer = nil
        }
        let waiting = lock.withLock { () -> CheckedContinuation<(status: Int, data: Data), Error>? in
            let waiting = continuation
            continuation = nil
            return waiting
        }
        waiting?.resume(with: result)
    }
}
