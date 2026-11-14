import Foundation

// Card A720 (lead). The pair link `pitwall://pair?...` (CONTRACTS-7.md 5.1),
// the reading rule of a code (4.2) and the name rule (section 1, used by 4.3
// step 3, 4.6, 4.7 and 2.5). The link holds the code: it is never logged and
// never stored.

/// What `PairLink.parse` found.
public enum PairLinkResult: Equatable, Sendable {
    case link(PairLink)
    /// A link with another `v`: from a newer Pitwall (row 17 of 5.3).
    case newer
    /// Not a pairing link of this form (row 18 of 5.3).
    case broken
}

/// Why a name breaks the name rule (section 1). The phone writes the text
/// ("The name can't hold U+200D.", 5.2 step 1).
public enum DeviceNameProblem: Equatable, Sendable {
    case empty
    /// More than `Limits.deviceNameMax` characters (Unicode scalars).
    case tooLong
    /// The first scalar of the name that `PairLink.forbiddenNameScalars` holds.
    case forbidden(Unicode.Scalar)
}

/// One pair link: where the host is, its name, and the code.
public struct PairLink: Equatable, Sendable {
    /// The address as a bare IP literal in canonical form
    /// (`TailnetCheck.canonical`): IPv4, or IPv6 with no brackets.
    public var host: String
    /// 1 to 65535.
    public var port: Int
    /// The host name for people, as decoded from the link.
    public var name: String
    /// The code after the reading rule: `Limits.pairCodeChars` characters
    /// of the alphabet, upper case, no dash.
    public var code: String

    public init(host: String, port: Int, name: String, code: String) {
        self.host = host
        self.port = port
        self.name = name
        self.code = code
    }

    /// True only in a build for the Simulator: a link to a loopback host is
    /// then a link. Tests on macOS pass `allowLoopback: true`.
    public static var loopbackAllowed: Bool {
        #if targetEnvironment(simulator)
            true
        #else
            false
        #endif
    }

    /// Reads a link of 5.1: the scheme `pitwall`, the host `pair`, and the
    /// query keys `v`, `host`, `port`, `name` and `code`, each once.
    ///
    /// - `v` is read first. `1`: the form of 5.1. A plain decimal number
    ///   above 1 (digits only: no sign, no leading zero): `.newer`, whatever
    ///   the other keys hold. Anything else (missing, empty, `0`, `-1`,
    ///   `+2`, `01`, not a number): `.broken`.
    /// - `host` a bare IPv4 or IPv6 literal (`TailnetCheck.address`) that is
    ///   a tailnet address (`TailnetCheck.isTailnet`), or a loopback address
    ///   only when `allowLoopback`. Brackets, written or percent-encoded
    ///   (`%5B`, `%5D`), a name (`localhost` included), a zone or a port:
    ///   `.broken`. `PairLink.host` is the canonical text of the address.
    /// - `port` 1 to 65535 in decimal; `name` percent-encoded UTF-8 that
    ///   passes `nameProblem`; `code` that passes `readCode`.
    /// - An unknown key is ignored. A key twice, a missing or bad value, or
    ///   a link of more than `Limits.pairLinkMaxBytes` bytes (exactly that
    ///   many is a link): `.broken`.
    public static func parse(_ url: URL, allowLoopback: Bool = PairLink.loopbackAllowed) -> PairLinkResult {
        notBuilt("A720")
    }

    /// The link of this value, in the form of 5.1 with the keys in the order
    /// `v`, `host`, `port`, `name`, `code`; the host as a bare literal, never
    /// in brackets (`host=fd7a:115c:a1e0::1`), and the name percent-encoded
    /// as UTF-8 (`Marc%E2%80%99s%20Mac%20mini`). `parse` of it gives this
    /// value back. `nil` only when the system cannot make a URL of the text.
    public var url: URL? {
        notBuilt("A720")
    }

    /// The reading rule of 4.2: upper case; every "-" and space removed;
    /// "O" becomes "0", "I" and "L" become "1"; the result must be
    /// `Limits.pairCodeChars` characters of the Crockford alphabet
    /// `0123456789ABCDEFGHJKMNPQRSTVWXYZ`. The code, or `nil`.
    public static func readCode(_ text: String) -> String? {
        notBuilt("A720")
    }

    /// The name rule of section 1 (used by 4.3 step 3, 4.6 and 5.1): 1 to
    /// `Limits.deviceNameMax` characters (Unicode scalars), none of
    /// `forbiddenNameScalars`. `nil` when the name passes; else the first
    /// problem, in this order: empty, then the first forbidden scalar of the
    /// name, then too long. `tests/fixtures/keys/names.json` holds the answer
    /// of the engine for the same names.
    public static func nameProblem(_ name: String) -> DeviceNameProblem? {
        notBuilt("A720")
    }

    /// A name of a peer as the phone shows and stores it (2.5, 4.7): every
    /// scalar of `forbiddenNameScalars` removed, then cut to
    /// `Limits.deviceNameMax` scalars. `PairingSession.name` and the record
    /// that `PairingFile.paired` writes use it.
    static func cleanName(_ name: String) -> String {
        notBuilt("A720")
    }

    /// The scalars that the name rule forbids (section 1, "Name rule"), the
    /// same list as the engine's. The one place of the list on the phone:
    /// no rule reads `generalCategory`, whose tables change with the OS.
    /// U+200C and U+200D are allowed: emoji and scripts need them.
    static let forbiddenNameScalars: [ClosedRange<UInt32>] = [
        0x0000...0x001F, 0x007F...0x009F, 0x00AD...0x00AD, 0x061C...0x061C, 0x180E...0x180E, 0x200B...0x200B, 0x200E...0x200F,
        0x2028...0x202E, 0x2060...0x2064, 0x2066...0x206F, 0xFEFF...0xFEFF, 0xFFF9...0xFFFB, 0xE0001...0xE0001, 0xE0020...0xE007F,
    ]
}
