// An Apple TV opens no links and fetches nothing: it has the sounds that iCloud brings.
#if !os(tvOS)
import Foundation

/// Fetches the sound of a community show from the website (spec/community-sound.md, section 4).
///
/// - Only an address of the website over HTTPS is asked for, and an answer that sends the app on to
///   another host is not followed.
/// - Nothing about the person or the device goes along: no cookies, no credentials, nothing kept from
///   an earlier fetch, and the same few headers from every device.
/// - It stops as soon as more bytes have arrived than the link promised.
@MainActor
final class WebSoundFetcher: SoundFetcher {
    /// The host of `CommunitySound.address`.
    nonisolated static let host = "xfreebird.github.io"

    /// How it asks: see above. Tests look at it.
    let configuration: URLSessionConfiguration

    /// `network` stands in for the network in tests: classes that answer the requests themselves.
    init(network: [AnyClass]? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Otherwise the system writes the app's version, its own version and the person's languages here.
        configuration.httpAdditionalHeaders = ["User-Agent": "LightOfHuedot", "Accept-Language": "en", "Accept": "*/*"]
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        if let network {
            configuration.protocolClasses = network
        }
        self.configuration = configuration
    }

    /// An address this fetcher asks: the website's, over HTTPS.
    nonisolated static func isAllowed(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == host
    }

    func fetch(_ url: URL, limit: Int) async throws -> Data {
        guard Self.isAllowed(url) else { throw SoundFetchError.notAllowed }
        let receiver = Receiver(limit: limit)
        let session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                receiver.begin(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    /// Takes in what arrives, on the session's own queue, and ends the fetch as soon as it is not what
    /// was asked for.
    final class Receiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let limit: Int
        private let lock = NSLock()
        private var received = Data()
        private var failure: SoundFetchError?
        private var continuation: CheckedContinuation<Data, Error>?

        init(limit: Int) {
            self.limit = limit
        }

        func begin(_ continuation: CheckedContinuation<Data, Error>) {
            lock.withLock { self.continuation = continuation }
        }

        /// A redirect is followed only when it stays on the website and on HTTPS.
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            if let url = request.url, WebSoundFetcher.isAllowed(url) {
                completionHandler(request)
            } else {
                fail(.notAllowed, task)
                completionHandler(nil)
            }
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                fail(.notFound, dataTask)
                completionHandler(.cancel)
                return
            }
            // The website says how much is coming; more than was promised is not waited for.
            guard response.expectedContentLength <= Int64(limit) else {
                fail(.tooLarge, dataTask)
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let over = lock.withLock { () -> Bool in
                guard failure == nil else { return false }
                received.append(data)
                return received.count > limit
            }
            if over {
                fail(.tooLarge, dataTask)
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let (continuation, result) = lock.withLock { () -> (CheckedContinuation<Data, Error>?, Result<Data, Error>) in
                defer { self.continuation = nil }
                if let failure { return (self.continuation, .failure(failure)) }
                if error != nil { return (self.continuation, .failure(SoundFetchError.unreachable)) }
                return (self.continuation, .success(received))
            }
            continuation?.resume(with: result)
        }

        /// The first thing that went wrong is the one that is told; what arrived is let go.
        private func fail(_ error: SoundFetchError, _ task: URLSessionTask) {
            lock.withLock {
                if failure == nil {
                    failure = error
                    received = Data()
                }
            }
            task.cancel()
        }
    }
}
#endif
