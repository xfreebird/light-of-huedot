import Foundation

/// Where the sound of an MP3 begins and how long it is, to the sample.
///
/// An MP3 is made of frames of 1152 samples (576 in the slower formats), and an encoder needs some before the
/// first real sample and some after the last one, so what a decoder delivers is longer than the sound. An
/// encoder like LAME writes a frame of its own in front that says by how much; without it a loop has a gap at
/// its turn. This reads that frame.
struct MP3Turn: Equatable, Sendable {
    /// The byte the first frame of sound begins at, after the encoder's own frame.
    var from: UInt64
    /// So many samples that are decoded first are not part of the sound.
    var skip: Int
    /// How many samples the sound has.
    var count: Int

    /// A decoder's first samples come out this much late, whichever decoder it is.
    private static let decoderDelay = 529

    /// Nil when the file is not an MP3 that says it: then it is played as it is decoded.
    init?(file: URL) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 10) else { return nil }
        let start = Self.lengthOfTag([UInt8](head))
        guard (try? handle.seek(toOffset: UInt64(start))) != nil, let data = try? handle.read(upToCount: 2_048) else { return nil }
        self.init(frame: [UInt8](data), at: UInt64(start))
    }

    /// The tag with the title and the cover some files begin with (ID3v2), in bytes; 0 without one.
    private static func lengthOfTag(_ head: [UInt8]) -> Int {
        guard head.count == 10, head.starts(with: [0x49, 0x44, 0x33]) else { return 0 }
        let size = head[6..<10].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
        let hasFooter = head[5] & 0x10 != 0
        return 10 + size + (hasFooter ? 10 : 0)
    }

    /// `frame` is the beginning of the first frame, which is at the byte `at` of the file.
    init?(frame: [UInt8], at start: UInt64) {
        guard frame.count >= 4, frame[0] == 0xFF, frame[1] & 0xE0 == 0xE0 else { return nil }
        let version = (frame[1] >> 3) & 3 // 3 is MPEG 1, 2 is MPEG 2, 0 is MPEG 2.5
        let layer = (frame[1] >> 1) & 3 // 1 is layer III
        let bitrateIndex = Int(frame[2] >> 4), rateIndex = Int((frame[2] >> 2) & 3)
        guard version != 1, layer == 1, (1...14).contains(bitrateIndex), rateIndex < 3 else { return nil }
        let isFirst = version == 3
        let kilobits = isFirst
            ? [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
            : [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        let rate = [44_100, 48_000, 32_000][rateIndex] / (isFirst ? 1 : version == 2 ? 2 : 4)
        let samples = isFirst ? 1_152 : 576
        let length = samples / 8 * kilobits[bitrateIndex] * 1_000 / rate + Int((frame[2] >> 1) & 1)
        let isMono = frame[3] >> 6 == 3
        let mark = 4 + (isFirst ? (isMono ? 17 : 32) : (isMono ? 9 : 17))

        func number(_ at: Int) -> Int {
            frame[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
        }
        guard frame.count >= mark + 8,
              [Array("Xing".utf8), Array("Info".utf8)].contains(Array(frame[mark..<mark + 4]))
        else { return nil }
        let holds = number(mark + 4)
        // The number of frames has to be there; the bytes, the table and the quality may be.
        guard holds & 1 != 0 else { return nil }
        let encoder = mark + 12 + (holds & 2 != 0 ? 4 : 0) + (holds & 4 != 0 ? 100 : 0) + (holds & 8 != 0 ? 4 : 0)
        guard frame.count >= encoder + 24 else { return nil }
        let frames = number(mark + 8)
        let delay = Int(frame[encoder + 21]) << 4 | Int(frame[encoder + 22]) >> 4
        let padding = Int(frame[encoder + 22] & 0x0F) << 8 | Int(frame[encoder + 23])
        let count = frames * samples - delay - padding
        guard delay > 0, frames > 0, count > 0 else { return nil }
        from = start + UInt64(length)
        skip = delay + Self.decoderDelay
        self.count = count
    }
}
