import CryptoKit
import Foundation
import Security

/// HTTPS to one Hue Bridge.
///
/// A bridge's certificate is issued by Signify's private authority for the bridge id, and the app
/// connects by IP address, so ordinary validation can never succeed. The app pins instead: at pairing
/// it records the certificate the bridge shows (while someone is physically pressing its button),
/// and afterwards it talks only to a device that presents exactly that certificate.
final class HueTransport: HueHTTP, @unchecked Sendable {
    let host: String
    private let trust: BridgeTrust
    private let session: URLSession

    /// - Parameter pinnedFingerprint: the certificate to insist on, or `nil` before pairing,
    ///   when any certificate is accepted and recorded in `observedFingerprint`.
    init(host: String, pinnedFingerprint: String?) {
        self.host = host
        trust = BridgeTrust(host: host, pinned: pinnedFingerprint)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 15
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    /// SHA-256 of the certificate the bridge presented most recently, lowercase hex.
    var observedFingerprint: String? {
        trust.observed
    }

    func send(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?,
        timeout: TimeInterval
    ) async throws -> (status: Int, data: Data) {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        guard let url = components.url else {
            throw HueError.unreachable(L10n.hueErrorAddressInvalid)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw HueError.malformed }
            return (http.statusCode, data)
        } catch let error as HueError {
            throw error
        } catch {
            if trust.takeMismatch() {
                throw HueError.identityChanged
            }
            throw HueError.unreachable(error.localizedDescription)
        }
    }
}

/// Decides whether the TLS peer is the bridge this app expects.
private final class BridgeTrust: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let host: String
    private let pinned: String?
    private let lock = NSLock()
    private var lastObserved: String?
    private var mismatch = false

    init(host: String, pinned: String?) {
        self.host = host
        self.pinned = pinned
    }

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

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            return (.performDefaultHandling, nil)
        }
        guard space.host == host,
              let serverTrust = space.serverTrust,
              let leaf = (SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate])?.first else {
            return (.cancelAuthenticationChallenge, nil)
        }
        let der = SecCertificateCopyData(leaf) as Data
        let fingerprint = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()

        let accepted = lock.withLock { () -> Bool in
            lastObserved = fingerprint
            let matches = pinned == nil || pinned == fingerprint
            if !matches {
                mismatch = true
            }
            return matches
        }
        return accepted ? (.useCredential, URLCredential(trust: serverTrust)) : (.cancelAuthenticationChallenge, nil)
    }
}
