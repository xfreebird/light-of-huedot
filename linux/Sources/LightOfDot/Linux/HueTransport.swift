import Foundation

/// HTTPS to one Hue Bridge.
///
/// A bridge's certificate is issued by Signify's private authority for the bridge id, and the app
/// connects by IP address, so ordinary validation can never succeed. The app pins instead: at pairing
/// it records the certificate the bridge shows (while someone is physically pressing its button),
/// and afterwards it talks only to a device that presents exactly that certificate.
///
/// The same as the iOS app's class of this name, on libsoup instead of URLSession, which outside Apple's
/// systems has no way to let the app decide about a certificate.
final class HueTransport: HueHTTP, @unchecked Sendable {
    let host: String
    private let port: Int?
    private let trust: BridgeTrust
    private let client: HTTPSClient

    /// - Parameter pinnedFingerprint: the certificate to insist on, or `nil` before pairing,
    ///   when any certificate is accepted and recorded in `observedFingerprint`.
    convenience init(host: String, pinnedFingerprint: String?) {
        self.init(host: host, port: nil, pinnedFingerprint: pinnedFingerprint)
    }

    /// - Parameters:
    ///   - port: a bridge listens on 443; tests put a stand-in elsewhere.
    ///   - checksAtHandshake: see `HTTPSClient`.
    init(host: String, port: Int?, pinnedFingerprint: String?, checksAtHandshake: Bool = true) {
        self.host = host
        self.port = port
        trust = BridgeTrust(pinned: pinnedFingerprint)
        client = HTTPSClient(trust: trust, checksAtHandshake: checksAtHandshake)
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
        guard HueDiscovery.normalizedHost(host) == host, path.hasPrefix("/") else {
            throw HueError.unreachable(L10n.hueErrorAddressInvalid)
        }
        let url = "https://\(host)\(port.map { ":\($0)" } ?? "")\(path)"
        do {
            return try await client.send(method: method, url: url, headers: headers, body: body, timeout: timeout)
        } catch NetworkFailure.refusedCertificate {
            throw HueError.identityChanged
        } catch NetworkFailure.invalidAddress {
            throw HueError.unreachable(L10n.hueErrorAddressInvalid)
        } catch NetworkFailure.timedOut {
            throw HueError.unreachable(L10n.hueErrorNoAnswer)
        } catch NetworkFailure.failed(let reason) {
            throw HueError.unreachable(reason)
        } catch {
            throw HueError.unreachable(String(describing: error))
        }
    }
}
