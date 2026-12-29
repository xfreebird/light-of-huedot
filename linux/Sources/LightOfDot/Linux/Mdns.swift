import Foundation
import Glibc

/// A bridge as it announces itself on the local network. Only what the announcement itself says.
struct AnnouncedBridge: Equatable, Sendable {
    var address: String
    /// The name it gives its service, such as "Hue Bridge - 1A2B3C".
    var name: String?
    var bridgeID: String?
    var modelID: String?
}

/// The few parts of multicast DNS (RFC 6762) and DNS service discovery (RFC 6763) the app needs: asking who
/// offers `_hue._tcp` and reading the answers. The Windows app has the same in C#.
enum MdnsMessage {
    static let hueService = "_hue._tcp.local"

    private static let typeA: UInt16 = 1
    private static let typePTR: UInt16 = 12
    private static let typeTXT: UInt16 = 16
    private static let typeSRV: UInt16 = 33
    private static let maxPointerJumps = 16

    /// A question for the pointer records of `service`. With `unicastResponse` the answer is asked for
    /// directly, to the port the question came from.
    static func query(service: String = hueService, unicastResponse: Bool = true) -> [UInt8] {
        var packet: [UInt8] = [
            0, 0, // id
            0, 0, // flags: a standard query
            0, 1, // one question
            0, 0, 0, 0, 0, 0,
        ]
        for label in service.split(separator: ".") {
            let bytes = Array(label.utf8.prefix(63))
            packet.append(UInt8(bytes.count))
            packet += bytes
        }
        packet += [0, 0, UInt8(typePTR), unicastResponse ? 0x80 : 0x00, 1] // … class IN
        return packet
    }

    /// The bridges an answer names. `sender` is where the answer came from; it is the bridge's address when
    /// the answer carries none. A packet that cannot be read names no bridges.
    static func bridges(in packet: [UInt8], sender: String?, service: String = hueService) -> [AnnouncedBridge] {
        var bridges: [AnnouncedBridge] = []
        guard packet.count >= 12 else { return bridges }
        // Only answers count: a question asked by another device names no bridge.
        guard packet[2] & 0x80 != 0 else { return bridges }
        let questions = Int(packet[4]) << 8 | Int(packet[5])
        let records = (Int(packet[6]) << 8 | Int(packet[7])) + (Int(packet[8]) << 8 | Int(packet[9])) + (Int(packet[10]) << 8 | Int(packet[11]))
        var at = 12
        for _ in 0..<questions {
            guard name(in: packet, end: packet.count, at: &at) != nil, at + 4 <= packet.count else { return bridges }
            at += 4
        }

        let wanted = service.lowercased()
        let suffix = "." + wanted
        var instances: [String] = []
        var spelled: [String: String] = [:]
        var targets: [String: String] = [:]
        var texts: [String: [String: String]] = [:]
        var addresses: [String: String] = [:]

        func instance(_ name: String) {
            let key = name.lowercased()
            if spelled[key] == nil {
                spelled[key] = name
                instances.append(key)
            }
        }

        for _ in 0..<records {
            guard let owner = name(in: packet, end: packet.count, at: &at), at + 10 <= packet.count else { break }
            let type = UInt16(packet[at]) << 8 | UInt16(packet[at + 1])
            let length = Int(packet[at + 8]) << 8 | Int(packet[at + 9])
            at += 10
            guard at + length <= packet.count else { break }
            let data = at
            at += length
            let key = owner.lowercased()
            switch type {
            case typePTR where key == wanted:
                var cursor = data
                if let found = name(in: packet, end: data + length, at: &cursor) {
                    instance(found)
                }
            case typeSRV where length > 6 && key.hasSuffix(suffix):
                var cursor = data + 6
                if let target = name(in: packet, end: data + length, at: &cursor) {
                    targets[key] = target.lowercased()
                    instance(owner)
                }
            case typeTXT where key.hasSuffix(suffix):
                texts[key] = attributes(packet[data..<(data + length)])
                instance(owner)
            case typeA where length == 4:
                addresses[key] = packet[data..<(data + 4)].map { String($0) }.joined(separator: ".")
            default:
                break
            }
        }

        for key in instances {
            guard let address = targets[key].flatMap({ addresses[$0] }) ?? sender, !address.isEmpty else { continue }
            let attributes = texts[key] ?? [:]
            func attribute(_ name: String) -> String? {
                attributes[name].flatMap { $0.isEmpty ? nil : $0 }
            }
            // "Hue Bridge - 1A2B3C._hue._tcp.local" is the service "Hue Bridge - 1A2B3C".
            let full = spelled[key] ?? key
            let label = full.count > suffix.count ? String(full.dropLast(suffix.count)) : nil
            bridges.append(AnnouncedBridge(
                address: address,
                name: label.flatMap { $0.isEmpty ? nil : $0 },
                bridgeID: attribute("bridgeid")?.lowercased(),
                modelID: attribute("modelid")
            ))
        }
        return bridges
    }

    /// The "key=value" strings of a text record; keys are compared without regard to case.
    private static func attributes(_ data: ArraySlice<UInt8>) -> [String: String] {
        var found: [String: String] = [:]
        var at = data.startIndex
        while at < data.endIndex {
            let length = Int(data[at])
            at += 1
            guard at + length <= data.endIndex else { break }
            let entry = String(decoding: data[at..<(at + length)], as: UTF8.self)
            at += length
            if let equals = entry.firstIndex(of: "="), equals != entry.startIndex {
                let key = entry[..<equals].lowercased()
                if found[key] == nil {
                    found[key] = String(entry[entry.index(after: equals)...])
                }
            }
        }
        return found
    }

    /// A name at `at`, labels joined with dots, following the pointers that let a packet say a name once
    /// and refer to it afterwards. Nothing past `end` belongs to it. Nil when the packet is damaged.
    private static func name(in packet: [UInt8], end: Int, at: inout Int) -> String? {
        var labels: [String] = []
        var total = 0
        var cursor = at
        var jumps = 0
        var jumped = false
        while true {
            guard cursor < end else { return nil }
            let length = Int(packet[cursor])
            if length == 0 {
                cursor += 1
                break
            }
            if length & 0xC0 == 0xC0 {
                jumps += 1
                guard cursor + 1 < end, jumps <= maxPointerJumps else { return nil }
                let target = (length & 0x3F) << 8 | Int(packet[cursor + 1])
                if !jumped {
                    at = cursor + 2
                }
                jumped = true
                cursor = target
                continue
            }
            guard length & 0xC0 == 0, cursor + 1 + length <= end else { return nil }
            labels.append(String(decoding: packet[(cursor + 1)..<(cursor + 1 + length)], as: UTF8.self))
            total += length + 1
            guard total <= 1_024 else { return nil }
            cursor += 1 + length
        }
        if !jumped {
            at = cursor
        }
        return labels.joined(separator: ".")
    }
}

/// Asks the local network which Hue Bridges are on it and passes on what answers. The question goes out on
/// every network the computer is on, and again every little while, because an answer can get lost and a
/// firewall lets answers in only for a moment after a question went out.
///
/// It asks from a port of its own and wants the answer sent there, so it needs no part of the system's own
/// mDNS service (Avahi) and works the same inside a Flatpak.
final class MdnsListener: @unchecked Sendable {
    /// When the question is asked, in milliseconds after listening started; then every two seconds.
    private static let firstQuestionsMs = [0, 500, 1_500]
    private static let laterQuestionsEveryMs = 2_000

    private let lock = NSLock()
    private var stopped = false

    /// Calls `heard` for every announcement, on a thread of its own, until `stop()`.
    func start(heard: @escaping @Sendable (AnnouncedBridge) -> Void) {
        let thread = Thread { [self] in
            listen(heard)
        }
        thread.name = "lightofhuedot-mdns"
        thread.start()
    }

    func stop() {
        lock.withLock { stopped = true }
    }

    private var isStopped: Bool {
        lock.withLock { stopped }
    }

    private func listen(_ heard: (AnnouncedBridge) -> Void) {
        let sockets = Self.open()
        defer { sockets.forEach { close($0) } }
        guard !sockets.isEmpty else { return }

        let query = MdnsMessage.query()
        var everyone = sockaddr_in()
        everyone.sin_family = sa_family_t(AF_INET)
        everyone.sin_port = in_port_t(5353).bigEndian
        inet_pton(AF_INET, "224.0.0.251", &everyone.sin_addr)

        let started = DispatchTime.now().uptimeNanoseconds
        var asked = 0
        var nextQuestionMs = Self.firstQuestionsMs[0]
        var buffer = [UInt8](repeating: 0, count: 9_000)
        var watched = sockets.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }

        while !isStopped {
            let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
            if elapsedMs >= nextQuestionMs {
                for socket in sockets {
                    // A network that does not take the question is passed over; the others may.
                    _ = withUnsafePointer(to: &everyone) { address in
                        address.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            sendto(socket, query, query.count, Int32(MSG_NOSIGNAL), $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
                asked += 1
                nextQuestionMs = asked < Self.firstQuestionsMs.count ? Self.firstQuestionsMs[asked] : elapsedMs + Self.laterQuestionsEveryMs
            }
            // Short waits, so that stop() is noticed soon.
            guard poll(&watched, nfds_t(watched.count), 200) > 0 else { continue }
            for entry in watched where entry.revents & Int16(POLLIN) != 0 {
                var from = sockaddr_in()
                var size = socklen_t(MemoryLayout<sockaddr_in>.size)
                let received = withUnsafeMutablePointer(to: &from) { address in
                    address.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        recvfrom(entry.fd, &buffer, buffer.count, Int32(MSG_DONTWAIT), $0, &size)
                    }
                }
                guard received > 0 else { continue }
                var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                let sender = inet_ntop(AF_INET, &from.sin_addr, &text, socklen_t(text.count)) != nil ? String(cString: text) : nil
                for bridge in MdnsMessage.bridges(in: Array(buffer[0..<received]), sender: sender) {
                    heard(bridge)
                }
            }
        }
    }

    /// One socket per IPv4 address of every network that is up and carries multicast.
    private static func open() -> [Int32] {
        var sockets: [Int32] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&list) == 0 {
            defer { freeifaddrs(list) }
            var next = list
            while let entry = next {
                defer { next = entry.pointee.ifa_next }
                let flags = Int32(entry.pointee.ifa_flags)
                guard flags & Int32(IFF_UP) != 0, flags & Int32(IFF_MULTICAST) != 0, flags & Int32(IFF_LOOPBACK) == 0,
                      let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
                let local = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                if let socket = open(local) {
                    sockets.append(socket)
                }
            }
        }
        if sockets.isEmpty, let any = open(in_addr(s_addr: INADDR_ANY)) {
            sockets.append(any)
        }
        return sockets
    }

    private static func open(_ local: in_addr) -> Int32? {
        let descriptor = socket(AF_INET, Int32(SOCK_DGRAM.rawValue) | Int32(SOCK_CLOEXEC.rawValue), 0)
        guard descriptor >= 0 else { return nil }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = local
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            close(descriptor)
            return nil
        }
        if local.s_addr != INADDR_ANY {
            var interface = local
            setsockopt(descriptor, Int32(IPPROTO_IP), IP_MULTICAST_IF, &interface, socklen_t(MemoryLayout<in_addr>.size))
        }
        var hops: Int32 = 255
        setsockopt(descriptor, Int32(IPPROTO_IP), IP_MULTICAST_TTL, &hops, socklen_t(MemoryLayout<Int32>.size))
        return descriptor
    }
}
