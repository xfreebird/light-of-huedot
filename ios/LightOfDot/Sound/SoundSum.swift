import CryptoKit
import Foundation

/// The SHA-256 of an audio file, as 64 hexadecimal digits in lower case: how the person's devices tell
/// whether they have the same file (spec/show-sound.md, section 4), and how the app knows that the sound
/// of a community show is the one its link named (spec/community-sound.md, section 4).
enum SoundSum {
    static func of(_ data: Data) -> String {
        text(SHA256.hash(data: data))
    }

    /// The file is read in pieces, so that a large one is never in memory whole. Nil when it cannot be read.
    static func of(_ file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let piece: Data?
            do {
                piece = try autoreleasepool { try handle.read(upToCount: 1 << 20) }
            } catch {
                return nil
            }
            guard let piece, !piece.isEmpty else { break }
            hasher.update(data: piece)
        }
        return text(hasher.finalize())
    }

    private static func text(_ digest: SHA256.Digest) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in digest {
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 15)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
