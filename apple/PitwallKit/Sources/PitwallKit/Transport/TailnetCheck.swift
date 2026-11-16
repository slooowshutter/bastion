import Foundation
import os

// Card A720 (lead). Is Tailscale on, on this device? And the forms of an IP
// address that the phone dials and compares (CONTRACTS-7.md 5.2 step 0,
// 3.2 and 4.6). Darwin only: `getifaddrs`, no UIKit, no AppKit.

public enum TailnetCheck {
    /// One address of one network interface of this device.
    public struct Interface: Equatable, Sendable {
        /// The name of the interface, for example "utun4" or "en0".
        public var name: String
        /// The address: 4 bytes (IPv4) or 16 bytes (IPv6), in network order.
        public var address: Data

        public init(name: String, address: Data) {
            self.name = name
            self.address = address
        }
    }

    /// True when an interface of this device whose name starts with "utun"
    /// holds a tailnet address: `hasTailnetAddress(in: interfaces())`.
    public static func hasTailnetAddress() -> Bool {
        hasTailnetAddress(in: interfaces())
    }

    /// True when one entry whose name starts with "utun" holds a tailnet
    /// address (`isTailnet`). An address of 100.64.0.0/10 on another
    /// interface does not count: mobile carriers give the cellular interface
    /// such addresses (RFC 6598).
    public static func hasTailnetAddress(in interfaces: [Interface]) -> Bool {
        interfaces.contains { $0.name.hasPrefix("utun") && isTailnet($0.address) }
    }

    /// The IPv4 and IPv6 addresses of the interfaces of this device, from
    /// `getifaddrs`. An interface with no address of those two families is
    /// left out. A failure of `getifaddrs` is logged with its `errno` and
    /// gives an empty list.
    public static func interfaces() -> [Interface] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else {
            // Read now: the logger takes its values lazily, and a call made
            // before it reads them could change `errno`.
            let code = errno
            logger.error("getifaddrs failed: errno \(code, privacy: .public)")
            return []
        }
        defer { freeifaddrs(first) }
        var list: [Interface] = []
        var next = first
        while let entry = next {
            next = entry.pointee.ifa_next
            guard let socket = entry.pointee.ifa_addr else { continue }
            let address: Data
            switch Int32(socket.pointee.sa_family) {
            case AF_INET:
                address = socket.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                    withUnsafeBytes(of: pointer.pointee.sin_addr) { Data($0) }
                }
            case AF_INET6:
                address = socket.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                    withUnsafeBytes(of: pointer.pointee.sin6_addr) { Data($0) }
                }
            default:
                continue
            }
            list.append(Interface(name: String(cString: entry.pointee.ifa_name), address: address))
        }
        return list
    }

    /// True for a tailnet address (section 1): 4 bytes in 100.64.0.0/10, or
    /// 16 bytes in fd7a:115c:a1e0::/48. Any other length is false.
    public static func isTailnet(_ address: Data) -> Bool {
        let bytes = [UInt8](address)
        switch bytes.count {
        case 4: return bytes[0] == 100 && bytes[1] & 0xC0 == 64
        case 16: return bytes[0..<6] == [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0]
        default: return false
        }
    }

    /// True for a loopback address as a URL or a link writes it: an IPv4
    /// literal in 127.0.0.0/8, or `::1` (with or without brackets). A name,
    /// `localhost` included, is false: a keyed record and a link hold an IP
    /// literal (5.1, 5.2 step 3).
    public static func isLoopback(host: String) -> Bool {
        guard let bytes = address(host) else { return false }
        if bytes.count == 4 { return bytes.first == 127 }
        return bytes == loopback6
    }

    /// The bytes of an IP literal: 4 for IPv4 in dotted decimal, 16 for
    /// IPv6 (in brackets or not, with no zone). `nil` for a name or a text
    /// that is not an address.
    public static func address(_ text: String) -> Data? {
        var literal = Substring(text)
        let bracketed = literal.hasPrefix("[") && literal.hasSuffix("]")
        if bracketed { literal = literal.dropFirst().dropLast() }
        // Only the characters of a literal: no zone, no port, no name, no NUL
        // that would cut the C string.
        guard !literal.isEmpty, literal.utf8.allSatisfy({ isLiteralByte($0) }) else { return nil }
        let value = String(literal)
        if !bracketed {
            var v4 = in_addr()
            if inet_pton(AF_INET, value, &v4) == 1 { return withUnsafeBytes(of: &v4) { Data($0) } }
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, value, &v6) == 1 { return withUnsafeBytes(of: &v6) { Data($0) } }
        return nil
    }

    /// The canonical text of an address of 4 or 16 bytes: dotted decimal
    /// for IPv4; RFC 5952 for IPv6 (lower case, no leading zeros, `::` for
    /// the longest run of two or more zero groups, the first such run when
    /// two are as long), with no brackets. `nil` for any other length.
    public static func canonical(_ address: Data) -> String? {
        let bytes = [UInt8](address)
        switch bytes.count {
        case 4:
            return bytes.map(String.init).joined(separator: ".")
        case 16:
            let groups = (0..<8).map { UInt16(bytes[2 * $0]) << 8 | UInt16(bytes[2 * $0 + 1]) }
            // The longest run of two or more zero groups; the first on a tie.
            var best = (start: -1, length: 1)
            var index = 0
            while index < 8 {
                guard groups[index] == 0 else {
                    index += 1
                    continue
                }
                var end = index
                while end < 8, groups[end] == 0 { end += 1 }
                if end - index > best.length { best = (index, end - index) }
                index = end
            }
            let text = { (range: Range<Int>) in range.map { String(groups[$0], radix: 16) }.joined(separator: ":") }
            guard best.start >= 0 else { return text(0..<8) }
            return text(0..<best.start) + "::" + text((best.start + best.length)..<8)
        default:
            return nil
        }
    }

    private static let logger = Logger(subsystem: "pitwall", category: "tailnet")

    private static let loopback6 = Data(repeating: 0, count: 15) + Data([1])

    private static func isLiteralByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "f"), UInt8(ascii: "A")...UInt8(ascii: "F"),
            UInt8(ascii: "."), UInt8(ascii: ":"):
            return true
        default:
            return false
        }
    }
}
