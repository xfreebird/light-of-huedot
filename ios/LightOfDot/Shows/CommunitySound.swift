import Foundation

/// The sound a show from the community gallery comes with, as its link names it: the file's name on the
/// website, its size and its SHA-256 (spec/community-sound.md, section 3). `ShowLink.sound(in:)` reads it.
///
/// Whatever arrives in a link is treated as something a stranger wrote. Only a name of the one plain form
/// is taken, so nothing but a file of the website's own folder of sounds can ever be asked for; the size
/// says when to stop reading, and the sum says whether what arrived is the file that was meant.
struct CommunitySound: Codable, Equatable, Sendable {
    /// Where the website serves the sounds. It is fixed here: nothing but the file's name comes from a link.
    static let address = "https://xfreebird.github.io/light-of-huedot/community/sounds/"
    static let maxNameCharacters = 64
    /// 5 MiB.
    static let maxBytes = 5 * 1024 * 1024

    /// The file's name: small letters and digits in groups joined by single hyphens, then `.mp3` or `.m4a`.
    let file: String
    /// The file's size in bytes, from 1 to `maxBytes`.
    let size: Int
    /// The file's SHA-256, as 64 hexadecimal digits in lower case.
    let sum: String

    /// A sound from the three values as a link writes them; nil when one is missing or not as the
    /// contract says.
    init?(file: String?, size: String?, sum: String?) {
        guard let file, let size, let sum,
              Self.isName(file), let bytes = Self.bytes(size), ShowSound.isSum(sum)
        else { return nil }
        self.file = file
        self.size = bytes
        self.sum = sum
    }

    /// The one address the file is fetched from.
    var url: URL? {
        URL(string: Self.address + file)
    }

    /// `[a-z0-9]+(-[a-z0-9]+)*\.(mp3|m4a)`, and no longer than 64 characters.
    private static func isName(_ text: String) -> Bool {
        guard text.unicodeScalars.count <= maxNameCharacters, let dot = text.lastIndex(of: ".") else { return false }
        let ending = text[text.index(after: dot)...]
        guard ending == "mp3" || ending == "m4a" else { return false }
        let groups = text[..<dot].split(separator: "-", omittingEmptySubsequences: false)
        return groups.allSatisfy { group in
            !group.isEmpty && group.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        }
    }

    /// A size in decimal as a link writes it: one to seven digits, the first not a zero, no more than
    /// `maxBytes`.
    private static func bytes(_ text: String) -> Int? {
        let digits = text.unicodeScalars
        guard (1...7).contains(digits.count), digits.first != "0",
              digits.allSatisfy({ ("0"..."9").contains($0) }),
              let value = Int(text), value <= maxBytes
        else { return nil }
        return value
    }
}

/// Fetches the sound of a community show from the website. This is the only time the app asks the
/// website for anything, and it happens only after the person chose to have the sound. In the app it is
/// `WebSoundFetcher`; tests put a stand-in here, so that none of them ever asks the real website.
@MainActor
protocol SoundFetcher: AnyObject {
    /// The bytes at `url`. Throws when the file cannot be had, when the answer is sent on to another host,
    /// and as soon as more than `limit` bytes have arrived.
    func fetch(_ url: URL, limit: Int) async throws -> Data
}

/// Why a sound could not be fetched.
enum SoundFetchError: Error, Equatable {
    /// Not an address of the website over HTTPS.
    case notAllowed
    /// The website answered with something other than the file.
    case notFound
    /// More bytes arrived than the link promised.
    case tooLarge
    /// No network, or the website does not answer.
    case unreachable
}
