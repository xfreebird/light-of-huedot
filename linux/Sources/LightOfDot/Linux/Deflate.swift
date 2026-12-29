import CZlib
import Foundation

/// Raw DEFLATE (RFC 1951, no wrapper), which is how a show is packed into a link. On Apple's systems the
/// shared `ShowLink` asks the Compression framework; here it asks zlib.
enum Deflate {
    static func pack(_ raw: Data) -> Data? {
        var stream = z_stream()
        guard huedot_deflate_raw_init(&stream) == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        let capacity = Int(deflateBound(&stream, UInt(raw.count)))
        var packed = [UInt8](repeating: 0, count: capacity)
        var source = [UInt8](raw)
        let status = source.withUnsafeMutableBufferPointer { input -> Int32 in
            packed.withUnsafeMutableBufferPointer { output -> Int32 in
                stream.next_in = input.baseAddress
                stream.avail_in = UInt32(input.count)
                stream.next_out = output.baseAddress
                stream.avail_out = UInt32(output.count)
                return deflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { return nil }
        return Data(packed.prefix(capacity - Int(stream.avail_out)))
    }

    /// Unpacks, and gives up as soon as more than `limit` bytes have come out, so that a small token cannot be
    /// made to fill the memory. Anything but a clean end is refused: broken data, or more than fits.
    static func unpack(_ packed: Data, limit: Int) -> Data? {
        guard !packed.isEmpty, limit >= 0 else { return nil }
        var stream = z_stream()
        guard huedot_inflate_raw_init(&stream) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        let capacity = limit + 1
        var raw = [UInt8](repeating: 0, count: capacity)
        var source = [UInt8](packed)
        let status = source.withUnsafeMutableBufferPointer { input -> Int32 in
            raw.withUnsafeMutableBufferPointer { output -> Int32 in
                stream.next_in = input.baseAddress
                stream.avail_in = UInt32(input.count)
                stream.next_out = output.baseAddress
                stream.avail_out = UInt32(output.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        let written = capacity - Int(stream.avail_out)
        guard status == Z_STREAM_END, written <= limit else { return nil }
        return Data(raw.prefix(written))
    }
}
