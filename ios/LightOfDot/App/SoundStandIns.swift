#if DEBUG
import Foundation

/// Stands in for the website when the app is started for its pictures: a file of this Mac or of the
/// device in place of the sound a community show comes with, or no answer at all.
///
///     -linksound <path>|offline|none
///
/// With `-screen import` the show on offer comes with that sound. With `-screen show` the show of `-show`
/// is as if it had just been added with it: a file that is there becomes its sound, and `offline` leaves
/// the offer to try again or to leave it on the show's screen. `none` takes such an offer away again.
@MainActor
final class StandInSoundSite: SoundFetcher {
    static let offline = "offline"
    static let none = "none"

    private let data: Data?
    /// The sound as a link would name it: the file's real size and sum, so that it passes the checks,
    /// or made-up ones when there is no file.
    let sound: CommunitySound?

    init(_ named: String) {
        let file = URL(fileURLWithPath: named)
        let data = named == Self.offline ? nil : try? Data(contentsOf: file)
        self.data = data
        let ending = file.pathExtension.lowercased() == "mp3" ? "mp3" : "m4a"
        if let data {
            sound = CommunitySound(file: "evening-glow." + ending, size: String(data.count), sum: SoundSum.of(data))
        } else {
            sound = CommunitySound(file: "evening-glow.m4a", size: "412345", sum: String(repeating: "0", count: 64))
        }
    }

    func fetch(_ url: URL, limit: Int) async throws -> Data {
        guard let data else { throw SoundFetchError.unreachable }
        guard data.count <= limit else { throw SoundFetchError.tooLarge }
        return data
    }
}
#endif
