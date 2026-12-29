import CSoup
import Foundation

/// The SHA-256 of an audio file, as 64 hexadecimal digits in lower case: how the app knows that the sound
/// of a community show is the one its link named (spec/community-sound.md, section 4). As in the iOS app's
/// `SoundSum.swift`, with GLib's checksum in place of Apple's.
enum SoundSum {
    static func of(_ data: Data) -> String {
        let sum = Sum()
        sum.add(data)
        return sum.text
    }

    /// The file is read in pieces, so that a large one is never in memory whole. Nil when it cannot be read.
    static func of(_ file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let sum = Sum()
        while true {
            let piece: Data?
            do {
                piece = try handle.read(upToCount: 1 << 20)
            } catch {
                return nil
            }
            guard let piece, !piece.isEmpty else { break }
            sum.add(piece)
        }
        return sum.text
    }

    private final class Sum {
        private let checksum = g_checksum_new(G_CHECKSUM_SHA256)

        deinit {
            g_checksum_free(checksum)
        }

        func add(_ data: Data) {
            data.withUnsafeBytes { bytes in
                guard let start = bytes.bindMemory(to: UInt8.self).baseAddress else { return }
                g_checksum_update(checksum, start, gssize(bytes.count))
            }
        }

        var text: String {
            String(cString: g_checksum_get_string(checksum))
        }
    }
}
