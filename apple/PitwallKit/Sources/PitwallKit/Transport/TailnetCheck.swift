import Foundation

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
        notBuilt("A720")
    }

    /// The IPv4 and IPv6 addresses of the interfaces of this device, from
    /// `getifaddrs`. An interface with no address of those two families is
    /// left out. A failure of `getifaddrs` is logged with its `errno` and
    /// gives an empty list.
    public static func interfaces() -> [Interface] {
        notBuilt("A720")
    }

    /// True for a tailnet address (section 1): 4 bytes in 100.64.0.0/10, or
    /// 16 bytes in fd7a:115c:a1e0::/48. Any other length is false.
    public static func isTailnet(_ address: Data) -> Bool {
        notBuilt("A720")
    }

    /// True for a loopback address as a URL or a link writes it: an IPv4
    /// literal in 127.0.0.0/8, or `::1` (with or without brackets). A name,
    /// `localhost` included, is false: a keyed record and a link hold an IP
    /// literal (5.1, 5.2 step 3).
    public static func isLoopback(host: String) -> Bool {
        notBuilt("A720")
    }

    /// The bytes of an IP literal: 4 for IPv4 in dotted decimal, 16 for
    /// IPv6 (in brackets or not, with no zone). `nil` for a name or a text
    /// that is not an address.
    public static func address(_ text: String) -> Data? {
        notBuilt("A720")
    }

    /// The canonical text of an address of 4 or 16 bytes: dotted decimal
    /// for IPv4; RFC 5952 for IPv6 (lower case, no leading zeros, `::` for
    /// the longest run of two or more zero groups, the first such run when
    /// two are as long), with no brackets. `nil` for any other length.
    public static func canonical(_ address: Data) -> String? {
        notBuilt("A720")
    }
}
