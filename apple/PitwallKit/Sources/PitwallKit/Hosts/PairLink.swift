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
        // The one form of 5.1: exactly "pitwall://pair?", so no other case of
        // the scheme, no user, no password, no port (even empty), no path,
        // and no fragment.
        let text = url.absoluteString
        guard text.utf8.count <= Limits.pairLinkMaxBytes, text.hasPrefix(PairLink.prefix),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.fragment == nil,
            let query = parts.percentEncodedQuery
        else { return .broken }

        // Each item as written: its decoded key, and its value still encoded
        // (nil for an item with no "=").
        var items: [(key: String?, value: Substring?)] = []
        for item in query.split(separator: "&", omittingEmptySubsequences: false) {
            let pair = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            items.append((pair[0].removingPercentEncoding, pair.count == 2 ? pair[1] : nil))
        }

        // `v` first, decoded as every value: a newer form may hold anything else.
        let versions = items.filter { $0.key == "v" }
        guard versions.count == 1, let version = versions[0].value?.removingPercentEncoding, isPlainDecimal(version) else {
            return .broken
        }
        if version != "1" { return .newer }

        // Every item of this form: a key that decodes and is not empty, and a
        // value that is not empty and decodes. An unknown key is then ignored.
        var values: [String: [String]] = [:]
        for item in items {
            guard let key = item.key, !key.isEmpty, let raw = item.value, !raw.isEmpty, let value = raw.removingPercentEncoding else {
                return .broken
            }
            values[key, default: []].append(value)
        }

        func one(_ key: String) -> String? {
            guard let list = values[key], list.count == 1 else { return nil }
            return list[0]
        }
        guard let hostText = one("host"), let portText = one("port"), let name = one("name"), let codeText = one("code") else {
            return .broken
        }

        // A bare literal only: brackets (written or decoded from %5B/%5D) and
        // zones are refused before the parser sees them.
        guard !hostText.contains(where: { $0 == "[" || $0 == "]" || $0 == "%" }), let address = TailnetCheck.address(hostText),
            TailnetCheck.isTailnet(address) || (allowLoopback && TailnetCheck.isLoopback(host: hostText)),
            let host = TailnetCheck.canonical(address)
        else { return .broken }

        guard isPlainDecimal(portText), portText.utf8.count <= 5, let port = Int(portText), (1...65535).contains(port) else {
            return .broken
        }
        guard nameProblem(name) == nil, let code = readCode(codeText) else { return .broken }
        return .link(PairLink(host: host, port: port, name: name, code: code))
    }

    /// The link of this value, in the form of 5.1 with the keys in the order
    /// `v`, `host`, `port`, `name`, `code`; the host as a bare literal, never
    /// in brackets (`host=fd7a:115c:a1e0::1`), and the name percent-encoded
    /// as UTF-8 (`Marc%E2%80%99s%20Mac%20mini`). `parse` of it gives this
    /// value back. `nil` only when the system cannot make a URL of the text.
    public var url: URL? {
        // Only a value that `parse` could give: a value made by hand with a
        // code like "X&host=…", a host in brackets, a long or IPv4-mapped
        // form, or a bad name would write a link that reads as another one.
        guard PairLink.readCode(code) == code, (1...65535).contains(port), PairLink.nameProblem(name) == nil,
            let address = TailnetCheck.address(host), TailnetCheck.canonical(address) == host,
            TailnetCheck.isTailnet(address) || (PairLink.loopbackAllowed && TailnetCheck.isLoopback(host: host)),
            let encodedName = name.addingPercentEncoding(withAllowedCharacters: PairLink.unreserved)
        else { return nil }
        let text = "\(PairLink.prefix)v=1&host=\(host)&port=\(port)&name=\(encodedName)&code=\(code)"
        guard text.utf8.count <= Limits.pairLinkMaxBytes else { return nil }
        return URL(string: text)
    }

    /// The reading rule of 4.2: upper case; every "-" and space removed;
    /// "O" becomes "0", "I" and "L" become "1"; the result must be
    /// `Limits.pairCodeChars` characters of the Crockford alphabet
    /// `0123456789ABCDEFGHJKMNPQRSTVWXYZ`. The code, or `nil`.
    public static func readCode(_ text: String) -> String? {
        var code = ""
        for scalar in text.unicodeScalars {
            // ASCII only: a case mapping of another script (ß to SS) must not
            // make a code out of a text that is not one.
            guard scalar.isASCII else { return nil }
            var char = Character(scalar)
            if char == "-" || char == " " { continue }
            if let upper = char.uppercased().first { char = upper }
            switch char {
            case "O": char = "0"
            case "I", "L": char = "1"
            default: break
            }
            guard PairLink.codeAlphabet.contains(char) else { return nil }
            code.append(char)
        }
        return code.count == Limits.pairCodeChars ? code : nil
    }

    /// The name rule of section 1 (used by 4.3 step 3, 4.6 and 5.1): 1 to
    /// `Limits.deviceNameMax` characters (Unicode scalars), none of
    /// `forbiddenNameScalars`. `nil` when the name passes; else the first
    /// problem, in this order: empty, then the first forbidden scalar of the
    /// name, then too long. `tests/fixtures/keys/names.json` holds the answer
    /// of the engine for the same names.
    public static func nameProblem(_ name: String) -> DeviceNameProblem? {
        if name.isEmpty { return .empty }
        if let scalar = name.unicodeScalars.first(where: isForbidden) { return .forbidden(scalar) }
        if name.unicodeScalars.count > Limits.deviceNameMax { return .tooLong }
        return nil
    }

    /// A name of a peer as the phone shows and stores it (2.5, 4.7): every
    /// scalar of `forbiddenNameScalars` removed, then cut to
    /// `Limits.deviceNameMax` scalars. `PairingSession.name` and the record
    /// that `PairingFile.paired` writes use it.
    static func cleanName(_ name: String) -> String {
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: name.unicodeScalars.lazy.filter { !isForbidden($0) }.prefix(Limits.deviceNameMax))
        return String(kept)
    }

    /// The scalars that the name rule forbids (section 1, "Name rule"), the
    /// same list as the engine's. The one place of the list on the phone:
    /// no rule reads `generalCategory`, whose tables change with the OS.
    /// U+200C and U+200D are allowed: emoji and scripts need them.
    static let forbiddenNameScalars: [ClosedRange<UInt32>] = [
        0x0000...0x001F, 0x007F...0x009F, 0x00AD...0x00AD, 0x061C...0x061C, 0x180E...0x180E, 0x200B...0x200B, 0x200E...0x200F,
        0x2028...0x202E, 0x2060...0x2064, 0x2066...0x206F, 0xFEFF...0xFEFF, 0xFFF9...0xFFFB, 0xE0001...0xE0001, 0xE0020...0xE007F,
    ]

    /// The start of every link of 5.1.
    private static let prefix = "pitwall://pair?"

    /// The Crockford alphabet of a code (4.2).
    private static let codeAlphabet = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    /// The unreserved characters of RFC 3986: every other byte of a name is
    /// percent-encoded in a link.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        forbiddenNameScalars.contains { $0.contains(scalar.value) }
    }

    /// ASCII digits with no sign and no leading zero ("0" is not one).
    private static func isPlainDecimal(_ text: String) -> Bool {
        guard let first = text.utf8.first, first != UInt8(ascii: "0") else { return false }
        return text.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    }
}

// The code is a secret (5.1): no text of a value, no debug text and no
// `dump` shows it, so one `print` or interpolation cannot leak it.
extension PairLink: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "PairLink(host: \(host), port: \(port), name: \(name.debugDescription), code: <hidden>)"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["host": host, "port": port, "name": name, "code": "<hidden>"], displayStyle: .struct)
    }
}
