#if canImport(Compression)
import Compression
#endif
import Foundation

/// A show as a link that can be sent to someone else, and back again. The format is the one every
/// Light of Huedot app reads and writes; it is set down in spec/show-link.md.
///
/// A link holds a show's name and steps and nothing else: nothing about the person, the bridge or the lights.
/// Whatever arrives in a link is treated as something a stranger wrote.
enum ShowLink {
    /// What Share hands out. The token is behind the "#", so it is never sent to the web server.
    static let webPrefix = "https://xfreebird.github.io/light-of-huedot/show/#"
    /// What the button on that web page opens.
    static let appPrefix = "lightofhuedot://import/"
    /// The first character of every token this app can read.
    static let version: Character = "1"
    static let maxTokenCharacters = 16_384
    static let maxJSONBytes = 65_536

    // MARK: - Making a link

    /// The show as the text inside a token. Milliseconds are whole numbers and colours have at most three
    /// decimals. Two shows that come out the same here are the same show as far as a link can tell.
    static func json(for show: CustomShow) -> String {
        let clean = show.sanitized
        let steps = clean.steps.map { step -> String in
            let colours = step.colors.map { "[\(number($0.hue)),\(number($0.saturation)),\(number($0.brightness))]" }
            return "[\(Int(step.durationMs.rounded())),\(Int(step.fadeMs.rounded())),[\(colours.joined(separator: ","))]]"
        }
        return "{\"n\":\(quoted(clean.name)),\"s\":[\(steps.joined(separator: ","))]}"
    }

    static func token(for show: CustomShow) -> String? {
        let raw = Data(json(for: show).utf8)
        #if canImport(Compression)
        // Apple calls raw DEFLATE (RFC 1951, no wrapper) "zlib".
        guard let packed = try? (raw as NSData).compressed(using: .zlib) as Data else { return nil }
        #else
        guard let packed = Deflate.pack(raw) else { return nil }
        #endif
        let base64 = packed.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return String(version) + base64
    }

    static func webLink(for show: CustomShow) -> String? {
        token(for: show).map { webPrefix + $0 }
    }

    /// What Share hands to the system: one line that says what this is, and the link.
    static func shareText(for show: CustomShow) -> String? {
        guard let link = webLink(for: show) else { return nil }
        return L10n.shareMessage(show.sanitized.name) + "\n" + link
    }

    // MARK: - Reading a link

    /// The token inside a web link, an app link or a bare token, with whatever text is around it left out.
    static func token(in text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in [webPrefix, appPrefix, "/show/#", "import/"] {
            guard let found = text.range(of: prefix) else { continue }
            let token = String(text[found.upperBound...].prefix(while: isTokenCharacter))
            if isToken(token) {
                return token
            }
        }
        return isToken(text) ? text : nil
    }

    /// The show a link, an app link or a bare token holds, or nil when there is none that this app can read.
    /// The show has no id yet, and its name is empty when the link gave none: `CustomShow.sanitized` and the
    /// app give it both when it is added.
    static func show(from text: String) -> CustomShow? {
        guard let token = token(in: text), token.count <= maxTokenCharacters else { return nil }
        guard let packed = base64URL(String(token.dropFirst())),
              let raw = inflate(packed, limit: maxJSONBytes),
              let object = try? JSONSerialization.jsonObject(with: raw),
              let fields = object as? [String: Any],
              let list = fields["s"] as? [Any] else { return nil }

        let name = (fields["n"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var steps: [TimelineStep] = []
        for item in list.prefix(CustomShow.maxSteps) {
            guard let parts = item as? [Any], parts.count >= 3,
                  let length = finite(parts[0]), let fade = finite(parts[1]),
                  let listed = parts[2] as? [Any] else { continue }
            var colours: [StepColor] = []
            for entry in listed {
                if let values = entry as? [Any], values.count >= 3,
                   let hue = finite(values[0]), let saturation = finite(values[1]), let brightness = finite(values[2]) {
                    colours.append(StepColor(hue: hue, saturation: saturation, brightness: brightness).clamped)
                }
                if colours.count == TimelineStep.maxColors { break }
            }
            guard !colours.isEmpty else { continue }
            let duration = min(max(length, TimelineStep.durationRange.lowerBound), TimelineStep.durationRange.upperBound)
            steps.append(TimelineStep(durationMs: duration, fadeMs: min(max(fade, 0), duration), colors: colours))
        }
        guard !steps.isEmpty else { return nil }
        return CustomShow(id: "", name: String(name.prefix(CustomShow.maxNameLength)), steps: steps)
    }

    // MARK: - Pieces

    private static func isTokenCharacter(_ character: Character) -> Bool {
        guard character.isASCII else { return false }
        return character.isLetter || character.isNumber || character == "_" || character == "-"
    }

    /// The version, then at least eight more characters of base64url.
    private static func isToken(_ text: String) -> Bool {
        text.first == version && text.count >= 9 && text.allSatisfy(isTokenCharacter)
    }

    /// A value between 0 and 1 with at most three decimals and no zeros at the end: 0.5, 1, 0.083.
    private static func number(_ value: Double) -> String {
        let thousandths = Int((min(max(value, 0), 1) * 1_000).rounded())
        let whole = thousandths / 1_000
        let rest = thousandths % 1_000
        guard rest != 0 else { return String(whole) }
        var digits = String(rest)
        digits = String(repeating: "0", count: 3 - digits.count) + digits
        while digits.hasSuffix("0") { digits.removeLast() }
        return "\(whole).\(digits)"
    }

    private static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard let data = try? encoder.encode(text), let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        return json
    }

    /// A number as JSON has it. `true` and `false` are not numbers, though Foundation hands them over as such.
    private static func finite(_ value: Any) -> Double? {
        #if canImport(Darwin)
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        #else
        // Foundation outside Apple's systems has no such test; there a truth value is the one number stored as a `char`.
        guard let number = value as? NSNumber, String(cString: number.objCType) != "c" else { return nil }
        #endif
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    private static func base64URL(_ text: String) -> Data? {
        var base64 = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: "=", with: "")
        guard base64.count % 4 != 1 else { return nil }
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }

    /// Unpacks raw DEFLATE, and gives up as soon as more than `limit` bytes have come out, so that a small
    /// token cannot be made to fill the memory.
    private static func inflate(_ packed: Data, limit: Int) -> Data? {
        guard !packed.isEmpty else { return nil }
        #if canImport(Compression)
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(stream) }

        let capacity = limit + 1
        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { output.deallocate() }

        return packed.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Data? in
            guard let start = source.bindMemory(to: UInt8.self).baseAddress else { return nil }
            stream.pointee.src_ptr = start
            stream.pointee.src_size = packed.count
            stream.pointee.dst_ptr = output
            stream.pointee.dst_size = capacity
            let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
            let written = capacity - stream.pointee.dst_size
            // Anything but a clean end is refused: broken data, or more than fits.
            guard status == COMPRESSION_STATUS_END, written <= limit else { return nil }
            return Data(bytes: output, count: written)
        }
        #else
        return Deflate.unpack(packed, limit: limit)
        #endif
    }
}
