import CSoup
import Foundation

/// Fetches the sound of a community show from the website (spec/community-sound.md, section 4). It takes the
/// place of the iOS app's class of this name, on libsoup instead of URLSession.
///
/// - Only an address of the website over HTTPS is asked for, and an answer that sends the app on to
///   another host is not followed.
/// - Nothing about the person or the computer goes along: no cookies, no credentials, nothing kept from an
///   earlier fetch, and the same few headers from every computer.
/// - It stops as soon as more bytes have arrived than the link promised.
@MainActor
final class WebSoundFetcher: SoundFetcher {
    /// The host of `CommunitySound.address`.
    nonisolated static let host = "xfreebird.github.io"

    /// Where it asks. Tests put a stand-in of their own on this computer here.
    struct Site: Sendable {
        var host = WebSoundFetcher.host
        var port: Int?
        /// A file with the certificates to trust, in place of the computer's own.
        var trusted: String?
        /// The whole fetch has this long, in seconds.
        var patience = 120.0
    }

    nonisolated private let site: Site

    init(site: Site = Site()) {
        self.site = site
    }

    /// What goes along with a request.
    nonisolated static let headers = ["User-Agent": "LightOfHuedot", "Accept-Language": "en", "Accept": "*/*"]
    /// As many times the website may send the fetch on to another of its own addresses.
    nonisolated static let mostRedirects = 5

    /// An address this fetcher asks: the website's, over HTTPS.
    nonisolated static func isAllowed(_ url: URL, on site: Site = Site()) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == site.host && url.port == site.port
            && url.user == nil && url.password == nil
    }

    nonisolated func fetch(_ url: URL, limit: Int) async throws -> Data {
        guard Self.isAllowed(url, on: site) else { throw SoundFetchError.notAllowed }
        let fetch = Fetch(site: site, url: url, limit: limit)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let thread = Thread { continuation.resume(with: fetch.run()) }
                thread.name = "lightofhuedot-fetch"
                thread.start()
            }
        } onCancel: {
            fetch.cancel()
        }
    }
}

/// One fetch, on a thread of its own, which waits for the network as it goes.
private final class Fetch: @unchecked Sendable {
    private let site: WebSoundFetcher.Site
    private let url: URL
    private let limit: Int
    private let cancellable: UnsafeMutablePointer<GCancellable> = g_cancellable_new()

    init(site: WebSoundFetcher.Site, url: URL, limit: Int) {
        self.site = site
        self.url = url
        self.limit = limit
    }

    deinit {
        g_object_unref(cancellable)
    }

    /// Safe from any thread.
    func cancel() {
        g_cancellable_cancel(cancellable)
    }

    func run() -> Result<Data, Error> {
        let deadline = DispatchWorkItem { [self] in cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + site.patience, execute: deadline)
        defer { deadline.cancel() }

        // A session of its own for every fetch: no cookies, no cache, no connection from before.
        guard let session = huedot_soup_session_new_for_website(30, site.trusted) else {
            return .failure(SoundFetchError.unreachable)
        }
        defer { g_object_unref(session) }

        var next = url
        for _ in 0...WebSoundFetcher.mostRedirects {
            guard let message = soup_message_new("GET", next.absoluteString) else { return .failure(SoundFetchError.notFound) }
            defer { g_object_unref(UnsafeMutableRawPointer(message)) }
            // Where an answer leads is looked at here before anyone goes there.
            soup_message_set_flags(message, SOUP_MESSAGE_NO_REDIRECT)
            for (name, value) in WebSoundFetcher.headers {
                soup_message_headers_replace(soup_message_get_request_headers(message), name, value)
            }
            guard let stream = soup_session_send(session, message, cancellable, nil) else {
                return .failure(SoundFetchError.unreachable)
            }
            defer { g_object_unref(UnsafeMutableRawPointer(stream)) }
            let answer = soup_message_get_response_headers(message)
            let status = Int(soup_message_get_status(message).rawValue)
            if [301, 302, 303, 307, 308].contains(status) {
                guard let place = soup_message_headers_get_one(answer, "Location").map({ String(cString: $0) }),
                      let target = URL(string: place, relativeTo: next)?.absoluteURL,
                      WebSoundFetcher.isAllowed(target, on: site)
                else { return .failure(SoundFetchError.notAllowed) }
                next = target
                continue
            }
            guard status == 200 else { return .failure(SoundFetchError.notFound) }
            // The website says how much is coming; more than was promised is not waited for.
            if soup_message_headers_get_encoding(answer) == SOUP_ENCODING_CONTENT_LENGTH,
               soup_message_headers_get_content_length(answer) > Int64(limit) {
                return .failure(SoundFetchError.tooLarge)
            }
            return read(stream)
        }
        return .failure(SoundFetchError.notFound)
    }

    private func read(_ stream: UnsafeMutablePointer<GInputStream>) -> Result<Data, Error> {
        var received = Data()
        var piece = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = g_input_stream_read(stream, &piece, gsize(piece.count), cancellable, nil)
            guard count >= 0 else { return .failure(SoundFetchError.unreachable) }
            if count == 0 { return .success(received) }
            guard received.count + Int(count) <= limit else { return .failure(SoundFetchError.tooLarge) }
            received.append(contentsOf: piece[0..<Int(count)])
        }
    }
}
