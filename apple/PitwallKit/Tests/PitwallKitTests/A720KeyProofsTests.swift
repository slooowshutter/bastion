import CryptoKit
import Darwin
import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A720: the bytes of CONTRACTS-7.md 3.3 against the
// vectors that the lead made with openssl, the reading rule of a code (4.2),
// the pair link (5.1), the rule of a name (4.3 step 3) and the tailnet check
// (5.2 step 0).

// MARK: - The vectors

/// `tests/fixtures/keys/vectors.json` (3.3). Neither the Rust nor the Swift
/// code makes it (decision D27).
private struct Vectors: Decodable {
    struct Pair: Decodable {
        var pkcs8: String
        var scalar: String
        var `public`: String
    }
    struct Hashed: Decodable {
        var input: String
        var sha256: String
    }
    struct Mac: Decodable {
        var input: String
        var hmac: String
    }
    struct Signed: Decodable {
        var input: String
        var signature: String
    }
    struct Short: Decodable {
        var row: String
        var signature: String
    }

    var host: Pair
    var device: Pair
    var code: String
    var typed: String
    var host_id: String
    var device_id: String
    var client_nonce: String
    var host_nonce: String
    var expires_ms: UInt64
    var addresses: [String]
    var name: String
    var host_name: String
    var kind: Int
    var outcome: Int
    var reject_code: Int
    var pair_key: Hashed
    var request_proof: Mac
    var pending_proof: Mac
    var cancel_proof: Mac
    var pair_result: Signed
    var host_proof: Signed
    var device_proof: Signed
    var reject: Signed
    var short_signature: Short
    var host_fingerprint: String
}

private struct VectorsMissing: Error, CustomStringConvertible {
    var path: String
    var description: String {
        "\(path) is missing. The lead writes it in the shared change S1 (card S7b, CONTRACTS-7.md 3.3 and section 1, \"Name rule\"); this test cannot run without it."
    }
}

/// The one way to read a file of `tests/fixtures/keys/`: a clear failure
/// when the file is not there.
private func keyFixture(_ name: String) throws -> Data {
    let url = repoRoot.appendingPathComponent("tests/fixtures/keys/\(name)")
    guard FileManager.default.fileExists(atPath: url.path) else { throw VectorsMissing(path: url.path) }
    return try Data(contentsOf: url)
}

private func keyVectors() throws -> Vectors {
    try JSONDecoder().decode(Vectors.self, from: try keyFixture("vectors.json"))
}

/// Hex of the test itself: the code under test does not read its own vectors.
private func unhex(_ text: String) -> Data {
    var bytes = Data()
    var index = text.startIndex
    while index < text.endIndex, let next = text.index(index, offsetBy: 2, limitedBy: text.endIndex) {
        if let byte = UInt8(text[index..<next], radix: 16) { bytes.append(byte) }
        index = next
    }
    return bytes
}

/// An IP literal as bytes, by the system's own parser.
private func ip(_ text: String) -> Data {
    var v4 = in_addr()
    if inet_pton(AF_INET, text, &v4) == 1 { return withUnsafeBytes(of: &v4) { Data($0) } }
    var v6 = in6_addr()
    if inet_pton(AF_INET6, text, &v6) == 1 { return withUnsafeBytes(of: &v6) { Data($0) } }
    return Data()
}

private func sign(_ input: Data, scalar: String) throws -> Data {
    try P256.Signing.PrivateKey(rawRepresentation: unhex(scalar)).signature(for: input).rawRepresentation
}

@Test func a720_vectors() throws {
    let v = try keyVectors()
    let hostKey = unhex(v.host.public)
    let deviceKey = unhex(v.device.public)
    let clientNonce = unhex(v.client_nonce)
    let hostNonce = unhex(v.host_nonce)
    let addresses = v.addresses.map(ip)
    let kind = PWDeviceKind(rawValue: v.kind) ?? .unspecified
    let outcome = PWPairOutcome(rawValue: v.outcome) ?? .unspecified
    let code = PWRejectCode(rawValue: v.reject_code) ?? .unspecified

    // The reading rule gives the code; the pair key comes from it.
    #expect(PairLink.readCode(v.typed) == v.code)
    #expect(unhex(v.pair_key.input) == Data("pitwall-v2-pair-key".utf8) + Data(v.code.utf8))
    let pairKey = KeyProofs.pairKey(code: v.code)
    #expect(pairKey == unhex(v.pair_key.sha256))

    // Each input, byte for byte.
    let request = try KeyProofs.requestInput(deviceID: v.device_id, kind: kind, deviceKey: deviceKey, clientNonce: clientNonce, name: v.name)
    #expect(request == unhex(v.request_proof.input))
    let pending = try KeyProofs.pendingInput(
        hostID: v.host_id, hostKey: hostKey, deviceID: v.device_id, deviceKey: deviceKey, clientNonce: clientNonce, hostNonce: hostNonce,
        expiresMs: v.expires_ms, addresses: addresses, hostName: v.host_name)
    #expect(pending == unhex(v.pending_proof.input))
    let cancel = KeyProofs.cancelInput(hostID: v.host_id, deviceID: v.device_id, clientNonce: clientNonce, hostNonce: hostNonce)
    #expect(cancel == unhex(v.cancel_proof.input))
    let result = KeyProofs.resultInput(
        hostID: v.host_id, deviceID: v.device_id, deviceKey: deviceKey, clientNonce: clientNonce, hostNonce: hostNonce, outcome: outcome)
    #expect(result == unhex(v.pair_result.input))
    let hostProof = try KeyProofs.hostProofInput(hostID: v.host_id, clientNonce: clientNonce, hostNonce: hostNonce, addresses: addresses)
    #expect(hostProof == unhex(v.host_proof.input))
    let deviceProof = KeyProofs.deviceProofInput(hostID: v.host_id, hostKey: hostKey, deviceID: v.device_id, clientNonce: clientNonce, hostNonce: hostNonce)
    #expect(deviceProof == unhex(v.device_proof.input))
    let reject = KeyProofs.rejectInput(hostID: v.host_id, clientNonce: clientNonce, hostNonce: hostNonce, code: code)
    #expect(reject == unhex(v.reject.input))

    // The length byte of a name counts UTF-8 bytes, not characters (both names hold U+2019).
    #expect(try KeyProofs.nameBlock(v.name).first == UInt8(v.name.utf8.count))
    #expect(try KeyProofs.nameBlock(v.host_name).first == UInt8(v.host_name.utf8.count))

    // Every HMAC.
    for (input, mac) in [(request, v.request_proof.hmac), (pending, v.pending_proof.hmac), (cancel, v.cancel_proof.hmac)] {
        #expect(KeyProofs.hmac(key: pairKey, input) == unhex(mac))
        #expect(KeyProofs.hmacHolds(unhex(mac), key: pairKey, input))
        var broken = unhex(mac)
        broken[broken.startIndex] ^= 1
        #expect(!KeyProofs.hmacHolds(broken, key: pairKey, input))
        #expect(!KeyProofs.hmacHolds(unhex(mac).prefix(31), key: pairKey, input))
    }

    // Every signature of openssl, with the other side's key form, and the short one.
    let signed: [(Data, String, Data)] = [
        (result, v.pair_result.signature, hostKey), (hostProof, v.host_proof.signature, hostKey),
        (reject, v.reject.signature, hostKey), (deviceProof, v.device_proof.signature, deviceKey),
    ]
    for (input, signature, key) in signed {
        #expect(KeyProofs.verify(unhex(signature), of: input, publicKey: key))
        var broken = unhex(signature)
        broken[broken.startIndex + 40] ^= 1
        #expect(!KeyProofs.verify(broken, of: input, publicKey: key))
        #expect(!KeyProofs.verify(unhex(signature).prefix(63), of: input, publicKey: key))
    }
    #expect(v.short_signature.row == "host_proof")
    #expect(KeyProofs.verify(unhex(v.short_signature.signature), of: hostProof, publicKey: hostKey))
    #expect(!KeyProofs.verify(unhex(v.host_proof.signature), of: hostProof, publicKey: deviceKey))

    // Signatures made here, with the scalars of the vectors, verify with the public keys.
    #expect(try P256.Signing.PrivateKey(rawRepresentation: unhex(v.host.scalar)).publicKey.x963Representation == hostKey)
    for (input, key, scalar) in [(result, hostKey, v.host.scalar), (hostProof, hostKey, v.host.scalar), (reject, hostKey, v.host.scalar),
                                 (deviceProof, deviceKey, v.device.scalar)] {
        #expect(KeyProofs.verify(try sign(input, scalar: scalar), of: input, publicKey: key))
    }

    #expect(KeyProofs.isValidKey(hostKey) && KeyProofs.isValidKey(deviceKey))
    #expect(KeyProofs.fingerprint(hostKey) == v.host_fingerprint)
    #expect(KeyProofs.hex(hostKey) == v.host.public)
    #expect(KeyProofs.bytes(hex: v.host.public) == hostKey)
    #expect(KeyProofs.isValidID(v.host_id) && KeyProofs.isValidID(v.device_id))
}

@Test func a720_blocksAndChecks() throws {
    let v4 = Data([100, 64, 0, 1])
    let v6 = ip("fd7a:115c:a1e0::1")
    #expect(try KeyProofs.addressBlock([v4, v6]) == Data([2, 4]) + v4 + Data([16]) + v6)
    #expect(throws: KeyProofsError.badAddresses) { try KeyProofs.addressBlock([]) }
    #expect(throws: KeyProofsError.badAddresses) { try KeyProofs.addressBlock([Data([1, 2, 3])]) }
    #expect(throws: KeyProofsError.badAddresses) { try KeyProofs.addressBlock(Array(repeating: v4, count: Limits.pairAddressesMax + 1)) }
    #expect(try KeyProofs.addressBlock(Array(repeating: v4, count: Limits.pairAddressesMax)).first == UInt8(Limits.pairAddressesMax))

    #expect(try KeyProofs.nameBlock("home-mac") == Data([8]) + Data("home-mac".utf8))
    let longest = String(repeating: "\u{1F600}", count: Limits.deviceNameMax)
    #expect(try KeyProofs.nameBlock(longest).first == UInt8(4 * Limits.deviceNameMax))
    #expect(throws: KeyProofsError.badName) { try KeyProofs.nameBlock(longest + "a") }
    let key65 = P256.Signing.PrivateKey().publicKey.x963Representation
    let nonce = Data(repeating: 7, count: Limits.authNonceBytes)
    #expect(throws: KeyProofsError.badName) {
        try KeyProofs.pendingInput(
            hostID: "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5", hostKey: key65, deviceID: "7a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d", deviceKey: key65,
            clientNonce: nonce, hostNonce: nonce, expiresMs: 1, addresses: [v4], hostName: String(repeating: "m", count: Limits.deviceNameMax + 1))
    }
    #expect(throws: KeyProofsError.badName) {
        try KeyProofs.requestInput(
            deviceID: "7a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d", kind: .phone, deviceKey: key65, clientNonce: nonce,
            name: String(repeating: "m", count: Limits.deviceNameMax + 1))
    }

    let key = P256.Signing.PrivateKey().publicKey.x963Representation
    #expect(KeyProofs.isValidKey(key))
    #expect(!KeyProofs.isValidKey(key.prefix(64)))
    #expect(!KeyProofs.isValidKey(Data([0x04]) + Data(repeating: 0x01, count: 64)), "not a point of the curve")
    #expect(!KeyProofs.verify(Data(repeating: 1, count: 64), of: Data("x".utf8), publicKey: Data(repeating: 4, count: 65)))
    #expect(KeyProofs.fingerprint(key).count == 64)

    #expect(KeyProofs.isValidID("6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"))
    #expect(KeyProofs.isValidID("6f1c2d3e-4b5a-4c6d-0e7f-90a1b2c3d4e5"), "the variant is not checked, as the host's is_valid_id")
    #expect(!KeyProofs.isValidID("6F1C2D3E-4B5A-4C6D-8E7F-90A1B2C3D4E5"), "upper case")
    #expect(!KeyProofs.isValidID("6f1c2d3e-4b5a-1c6d-8e7f-90a1b2c3d4e5"), "not version 4")
    #expect(!KeyProofs.isValidID("6f1c2d3e4b5a4c6d8e7f90a1b2c3d4e5"))
    #expect(!KeyProofs.isValidID(""))
    #expect(KeyProofs.bytes(hex: "0aFF") == Data([0x0a, 0xff]))
    #expect(KeyProofs.bytes(hex: "abc") == nil)
    #expect(KeyProofs.bytes(hex: "zz") == nil)
}

// MARK: - The reading rule of a code (4.2)

@Test func a720_readCode() {
    let good: [(String, String)] = [
        ("K7QDM2XR9FTP", "K7QDM2XR9FTP"),
        ("k7qd-m2xr-9ftp", "K7QDM2XR9FTP"),
        ("K7QD M2XR 9FTP", "K7QDM2XR9FTP"),
        (" k7qd - m2xr - 9ftp ", "K7QDM2XR9FTP"),
        ("KOQDM2XR9FTP", "K0QDM2XR9FTP"),
        ("kiqdm2xr9ftl", "K1QDM2XR9FT1"),
        ("0123456789AB", "0123456789AB"),
        ("CDEFGHJKMNPQ", "CDEFGHJKMNPQ"),
        ("RSTVWXYZ0000", "RSTVWXYZ0000"),
    ]
    for (text, code) in good { #expect(PairLink.readCode(text) == code, "\(text)") }
    let bad = ["", "K7QDM2XR9FT", "K7QDM2XR9FTPX", "K7QDM2XR9FTU", "K7QD_M2XR_9FTP", "K7QD.M2XR.9FTP", "K7QDM2XR9FT!", "K7QDM2XR9FTÉ"]
    for text in bad { #expect(PairLink.readCode(text) == nil, "\(text)") }
}

// MARK: - The pair link (5.1)

private let example = "pitwall://pair?v=1&host=100.64.0.1&port=7433&name=home-mac&code=K7QDM2XR9FTP"

private func parse(_ text: String, loopback: Bool = false) -> PairLinkResult {
    guard let url = URL(string: text) else { return .broken }
    return PairLink.parse(url, allowLoopback: loopback)
}

@Test func a720_linkRoundTrip() throws {
    let link = PairLink(host: "100.64.0.1", port: 7433, name: "home-mac", code: "K7QDM2XR9FTP")
    #expect(parse(example) == .link(link))
    #expect(link.url?.absoluteString == example)

    let links = [
        link,
        PairLink(host: "fd7a:115c:a1e0::1", port: 49000, name: "Marc\u{2019}s Mac mini", code: "0123456789AB"),
        PairLink(host: "100.127.255.254", port: 1, name: "a & b = c?", code: "ZZZZZZZZZZZZ"),
        PairLink(host: "100.64.0.1", port: 65535, name: String(repeating: "\u{1F600}", count: Limits.deviceNameMax), code: "K7QDM2XR9FTP"),
    ]
    for one in links {
        let url = try #require(one.url, "\(one)")
        #expect(PairLink.parse(url, allowLoopback: false) == .link(one), "\(url)")
        #expect(url.absoluteString.utf8.count <= Limits.pairLinkMaxBytes)
    }

    // The code is read with the reading rule; an unknown key is ignored; the keys come in any order.
    #expect(parse("pitwall://pair?v=1&host=100.64.0.1&port=7433&name=home-mac&code=k7qd-m2xr-9ftp") == .link(link))
    #expect(parse(example + "&extra=1") == .link(link))
    #expect(parse("pitwall://pair?code=K7QDM2XR9FTP&name=home-mac&port=7433&host=100.64.0.1&v=1") == .link(link))
    #expect(parse("pitwall://pair?v=1&host=100.64.0.1&port=7433&name=Marc%E2%80%99s%20Mac&code=K7QDM2XR9FTP")
        == .link(PairLink(host: "100.64.0.1", port: 7433, name: "Marc\u{2019}s Mac", code: "K7QDM2XR9FTP")))

    // A link of exactly the limit is a link.
    let pad = Limits.pairLinkMaxBytes - example.utf8.count - "&pad=".utf8.count
    let longest = example + "&pad=" + String(repeating: "x", count: pad)
    #expect(longest.utf8.count == Limits.pairLinkMaxBytes)
    #expect(parse(longest) == .link(link))
}

/// The link that the engine writes for a host with only an IPv6 address
/// (e716_link_form): the bare literal, never in brackets, and the name
/// percent-encoded as UTF-8. The phone reads it and writes the same text.
@Test func a720_ipv6LinkOfTheHost() throws {
    let text = "pitwall://pair?v=1&host=fd7a:115c:a1e0::1&port=7433&name=Marc%E2%80%99s%20Mac%20mini&code=K7QDM2XR9FTP"
    let link = PairLink(host: "fd7a:115c:a1e0::1", port: 7433, name: "Marc\u{2019}s Mac mini", code: "K7QDM2XR9FTP")
    #expect(parse(text) == .link(link))
    #expect(link.url?.absoluteString == text)
    let v4 = PairLink(host: "100.64.0.1", port: 7433, name: "Marc\u{2019}s Mac mini", code: "K7QDM2XR9FTP")
    #expect(v4.url?.absoluteString == "pitwall://pair?v=1&host=100.64.0.1&port=7433&name=Marc%E2%80%99s%20Mac%20mini&code=K7QDM2XR9FTP")
    // An IPv6 literal in a long form is read; the value holds its canonical text.
    #expect(parse("pitwall://pair?v=1&host=FD7A:115C:A1E0:0:0:0:0:1&port=7433&name=home-mac&code=K7QDM2XR9FTP")
        == .link(PairLink(host: "fd7a:115c:a1e0::1", port: 7433, name: "home-mac", code: "K7QDM2XR9FTP")))
}

/// Brackets are not allowed in a query, and Foundation encodes them again:
/// a link with brackets, written or encoded, is broken.
@Test func a720_bracketsAreBroken() throws {
    let rest = "&port=7433&name=home-mac&code=K7QDM2XR9FTP"
    for host in ["%5Bfd7a:115c:a1e0::1%5D", "%5bfd7a:115c:a1e0::1%5d", "[fd7a:115c:a1e0::1]", "%5B100.64.0.1%5D", "[100.64.0.1]", "%5Bfd7a:115c:a1e0::1",
                 "fd7a:115c:a1e0::1%5D"] {
        #expect(parse("pitwall://pair?v=1&host=" + host + rest) == .broken, "\(host)")
    }
    // Made by hand, so that no parser of a test decides what a bracket becomes.
    var parts = URLComponents()
    parts.scheme = "pitwall"
    parts.host = "pair"
    parts.percentEncodedQuery = "v=1&host=%5Bfd7a:115c:a1e0::1%5D" + rest
    let url = try #require(parts.url)
    #expect(PairLink.parse(url, allowLoopback: true) == .broken)
}

@Test func a720_brokenLinks() {
    let host = "host=100.64.0.1", port = "port=7433", name = "name=home-mac", code = "code=K7QDM2XR9FTP"
    func link(_ parts: [String]) -> String { "pitwall://pair?" + parts.joined(separator: "&") }
    let broken: [(String, String)] = [
        ("https://pair?v=1&\(host)&\(port)&\(name)&\(code)", "another scheme"),
        ("pitwall://other?v=1&\(host)&\(port)&\(name)&\(code)", "another host of the link"),
        ("pitwall://pair", "no query"),
        (link([host, port, name, code]), "no v"),
        (link(["v=", host, port, name, code]), "an empty v"),
        (link(["v=one", host, port, name, code]), "a v that is not a number"),
        (link(["v=0", host, port, name, code]), "v 0"),
        (link(["v=-1", host, port, name, code]), "a negative v"),
        (link(["v=%2B2", host, port, name, code]), "a v with a sign"),
        (link(["v=01", host, port, name, code]), "a v with a leading zero"),
        (link(["v=1.0", host, port, name, code]), "a v that is not an integer"),
        (link(["v=1", port, name, code]), "no host"),
        (link(["v=1", "host=", port, name, code]), "an empty host"),
        (link(["v=1", "host=192.168.1.2", port, name, code]), "a host that is not on the tailnet"),
        (link(["v=1", "host=100.128.0.1", port, name, code]), "a host just past the tailnet range"),
        (link(["v=1", "host=home-mac", port, name, code]), "a name as host"),
        (link(["v=1", "host=2001:db8::1", port, name, code]), "an IPv6 host that is not on the tailnet"),
        (link(["v=1", "host=fd7a:115c:a1e0::1%25utun4", port, name, code]), "an IPv6 host with a zone"),
        (link(["v=1", "host=100.64.0.1:7433", port, name, code]), "a port inside the host"),
        (link(["v=1", host, name, code]), "no port"),
        (link(["v=1", host, "port=0", name, code]), "port 0"),
        (link(["v=1", host, "port=65536", name, code]), "a port over 65535"),
        (link(["v=1", host, "port=-1", name, code]), "a negative port"),
        (link(["v=1", host, "port=74a", name, code]), "a port that is not decimal"),
        (link(["v=1", host, port, code]), "no name"),
        (link(["v=1", host, port, "name=", code]), "an empty name"),
        (link(["v=1", host, port, "name=" + String(repeating: "a", count: Limits.deviceNameMax + 1), code]), "a name over the limit"),
        (link(["v=1", host, port, "name=Marc%E2%80%8B", code]), "a name with U+200B"),
        (link(["v=1", host, port, "name=Marc%E2%80%AE", code]), "a name with U+202E"),
        (link(["v=1", host, port, "name=home%0Amac", code]), "a name with a line end"),
        (link(["v=1", host, port, name]), "no code"),
        (link(["v=1", host, port, name, "code="]), "an empty code"),
        (link(["v=1", host, port, name, "code=K7QDM2XR9FT"]), "a code of 11 characters"),
        (link(["v=1", host, port, name, "code=K7QDM2XR9FTU"]), "a code with U"),
        (link(["v=1", host, port, name, code, code]), "a key twice"),
        (link(["v=1", "v=1", host, port, name, code]), "v twice"),
        (link(["v=1", host, port, name, code, "pad=" + String(repeating: "x", count: Limits.pairLinkMaxBytes)]), "a link over the limit"),
    ]
    for (text, why) in broken { #expect(parse(text) == .broken, "\(why): \(text)") }
}

@Test func a720_linkNameRule() {
    #expect(PairLink.nameProblem("home-mac") == nil)
    #expect(PairLink.nameProblem("Marc\u{2019}s iPhone") == nil)
    #expect(PairLink.nameProblem(String(repeating: "a", count: Limits.deviceNameMax)) == nil)
    #expect(PairLink.nameProblem(String(repeating: "\u{1F600}", count: Limits.deviceNameMax)) == nil)
    #expect(PairLink.nameProblem("") == .empty)
    #expect(PairLink.nameProblem(String(repeating: "a", count: Limits.deviceNameMax + 1)) == .tooLong)
    // A character of two scalars counts two.
    #expect(PairLink.nameProblem(String(repeating: "\u{1F44D}\u{1F3FD}", count: Limits.deviceNameMax / 2 + 1)) == .tooLong)
    // Emoji and scripts need the two joiners.
    #expect(PairLink.nameProblem("Marc\u{200D}s") == nil, "U+200D is allowed")
    #expect(PairLink.nameProblem("\u{1F468}\u{200D}\u{1F4BB} Mac") == nil, "an emoji ZWJ sequence")
    #expect(PairLink.nameProblem("a\u{200C}b") == nil, "U+200C is allowed")
    #expect(PairLink.nameProblem("Marc\u{200B}s") == .forbidden("\u{200B}"))
    #expect(PairLink.nameProblem("bell\u{0007}") == .forbidden("\u{0007}"))
    #expect(PairLink.nameProblem("a\u{2028}b") == .forbidden("\u{2028}"))
    #expect(PairLink.nameProblem("a\u{2029}b") == .forbidden("\u{2029}"))
    #expect(PairLink.nameProblem("\u{202E}evil\u{200B}") == .forbidden("\u{202E}"), "the first scalar that breaks the rule")
    // The order of the checks: the forbidden scalar comes before the length.
    #expect(PairLink.nameProblem(String(repeating: "a", count: Limits.deviceNameMax) + "\u{200B}") == .forbidden("\u{200B}"))
    #expect(PairLink.nameProblem(String(repeating: "a", count: Limits.deviceNameMax) + "\u{200D}") == .tooLong, "41 scalars with an allowed joiner")
}

/// Every range of the list of section 1, at its two ends, and the scalars
/// just outside it. A name with each of them, and nothing else wrong.
@Test func a720_nameRuleList() throws {
    let forbidden: [UInt32] = [
        0x0000, 0x001F, 0x007F, 0x009F, 0x00AD, 0x061C, 0x180E, 0x200B, 0x200E, 0x200F, 0x2028, 0x202E, 0x2060, 0x2064, 0x2066, 0x206F, 0xFEFF,
        0xFFF9, 0xFFFB, 0xE0001, 0xE0020, 0xE007F,
    ]
    for value in forbidden {
        let scalar = try #require(Unicode.Scalar(value))
        #expect(PairLink.nameProblem("ab" + String(Character(scalar))) == .forbidden(scalar), "U+\(String(value, radix: 16, uppercase: true))")
        #expect(PairLink.cleanName("a" + String(Character(scalar)) + "b") == "ab", "U+\(String(value, radix: 16, uppercase: true))")
    }
    let allowed: [UInt32] = [0x0020, 0x007E, 0x00A0, 0x00AE, 0x061B, 0x061D, 0x180D, 0x180F, 0x200A, 0x200C, 0x200D, 0x2027, 0x202F, 0x205F, 0x2065,
                             0x2070, 0xFEFE, 0xFF00, 0xFFF8, 0xFFFC, 0xE0000, 0xE0002, 0xE001F, 0xE0080]
    for value in allowed {
        let scalar = try #require(Unicode.Scalar(value))
        #expect(PairLink.nameProblem("ab" + String(Character(scalar))) == nil, "U+\(String(value, radix: 16, uppercase: true))")
    }
    // The cleaned name of a peer: the forbidden scalars go, then the cut to the limit.
    #expect(PairLink.cleanName("Marc\u{2019}s\u{200B} Mac\u{0007}") == "Marc\u{2019}s Mac")
    #expect(PairLink.cleanName("\u{200B}" + String(repeating: "m", count: Limits.deviceNameMax + 5)) == String(repeating: "m", count: Limits.deviceNameMax))
    #expect(PairLink.cleanName("home\u{200D}mac") == "home\u{200D}mac")
}

/// One case of `tests/fixtures/keys/names.json`: a name and the engine's answer.
private struct NameCase: Decodable {
    var name: String
    /// `ok`, `empty`, `too long`, or `forbidden U+XXXX`.
    var answer: String
}

/// The answer of `nameProblem` in the words of the shared file.
private func answer(_ problem: DeviceNameProblem?) -> String {
    switch problem {
    case nil: return "ok"
    case .empty: return "empty"
    case .tooLong: return "too long"
    case .forbidden(let scalar):
        let digits = String(scalar.value, radix: 16, uppercase: true)
        return "forbidden U+" + String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }
}

/// Both sides read the same names and must give the same answer (section 1,
/// "Name rule"). The engine skeleton writes the file (card S7b).
@Test func a720_nameRuleMatchesTheSharedFile() throws {
    let cases = try JSONDecoder().decode([NameCase].self, from: try keyFixture("names.json"))
    #expect(!cases.isEmpty)
    for one in cases {
        #expect(answer(PairLink.nameProblem(one.name)) == one.answer, "\(one.name.unicodeScalars.map { String($0.value, radix: 16) })")
    }
}

@Test func a720_newerLink() {
    #expect(parse("pitwall://pair?v=2&host=100.64.0.1&port=7433&name=home-mac&code=K7QDM2XR9FTP") == .newer)
    #expect(parse("pitwall://pair?v=10&host=100.64.0.1&port=7433&name=home-mac&code=K7QDM2XR9FTP") == .newer)
    #expect(parse("pitwall://pair?v=2&something=else") == .newer, "a newer form may hold other keys")
    #expect(parse("pitwall://pair?v=99999999999999999999999&host=x") == .newer, "a plain decimal above 1, however long")
}

@Test func a720_loopbackOnlyWhenAllowed() {
    let v4 = "pitwall://pair?v=1&host=127.0.0.1&port=49000&name=home-mac&code=K7QDM2XR9FTP"
    let v6 = "pitwall://pair?v=1&host=::1&port=49000&name=home-mac&code=K7QDM2XR9FTP"
    #expect(parse(v4, loopback: false) == .broken)
    #expect(parse(v6, loopback: false) == .broken)
    #expect(parse(v4, loopback: true) == .link(PairLink(host: "127.0.0.1", port: 49000, name: "home-mac", code: "K7QDM2XR9FTP")))
    #expect(parse(v6, loopback: true) == .link(PairLink(host: "::1", port: 49000, name: "home-mac", code: "K7QDM2XR9FTP")))
    #expect(!PairLink.loopbackAllowed, "tests on macOS are not a build for the Simulator")
    // The host of a link is an address: a name is broken, loopback or not.
    let named = "pitwall://pair?v=1&host=localhost&port=49000&name=home-mac&code=K7QDM2XR9FTP"
    #expect(parse(named, loopback: true) == .broken)
    #expect(parse("pitwall://pair?v=1&host=%5B::1%5D&port=49000&name=home-mac&code=K7QDM2XR9FTP", loopback: true) == .broken)
}

// MARK: - The tailnet check and the forms of an address (5.2)

@Test func a720_loopbackIsAnAddress() {
    for host in ["127.0.0.1", "127.1.2.3", "::1", "[::1]"] { #expect(TailnetCheck.isLoopback(host: host), "\(host)") }
    for host in ["100.64.0.1", "home-mac", "localhost", "128.0.0.1", "fd7a:115c:a1e0::1", ""] {
        #expect(!TailnetCheck.isLoopback(host: host), "\(host)")
    }
}

@Test func a720_tailnetRanges() {
    for text in ["100.64.0.0", "100.64.0.1", "100.127.255.255", "fd7a:115c:a1e0::", "fd7a:115c:a1e0::1", "fd7a:115c:a1e0:ffff:ffff:ffff:ffff:ffff"] {
        #expect(TailnetCheck.isTailnet(ip(text)), "\(text)")
    }
    for text in ["100.63.255.255", "100.128.0.0", "10.0.0.1", "127.0.0.1", "fd7a:115c:a1e1::1", "fd7a:115c:a0e0::1", "::1"] {
        #expect(!TailnetCheck.isTailnet(ip(text)), "\(text)")
    }
    #expect(!TailnetCheck.isTailnet(Data([100, 64, 0])))
    #expect(!TailnetCheck.isTailnet(Data()))

    #expect(TailnetCheck.address("100.64.0.1") == Data([100, 64, 0, 1]))
    #expect(TailnetCheck.address("fd7a:115c:a1e0::1") == ip("fd7a:115c:a1e0::1"))
    #expect(TailnetCheck.address("[fd7a:115c:a1e0::1]") == ip("fd7a:115c:a1e0::1"))
    for text in ["home-mac", "1.2.3", "100.64.0.256", "fe80::1%en0", "", "[100.64.0.1]"] { #expect(TailnetCheck.address(text) == nil, "\(text)") }
}

@Test func a720_tailnetOnlyOnUtun() {
    let tailnet4 = Data([100, 101, 102, 103])
    let tailnet6 = ip("fd7a:115c:a1e0::5")
    typealias Interface = TailnetCheck.Interface
    #expect(TailnetCheck.hasTailnetAddress(in: [Interface(name: "utun3", address: tailnet4)]))
    #expect(TailnetCheck.hasTailnetAddress(in: [Interface(name: "en0", address: Data([192, 168, 1, 2])), Interface(name: "utun4", address: tailnet6)]))
    #expect(!TailnetCheck.hasTailnetAddress(in: [Interface(name: "pdp_ip0", address: Data([100, 70, 1, 2]))]), "a carrier's address of 100.64.0.0/10")
    #expect(!TailnetCheck.hasTailnetAddress(in: [Interface(name: "en0", address: tailnet4)]))
    #expect(!TailnetCheck.hasTailnetAddress(in: [Interface(name: "utun2", address: Data([10, 0, 0, 1]))]))
    #expect(!TailnetCheck.hasTailnetAddress(in: []))

    // The real list of this Mac holds at least its loopback.
    let interfaces = TailnetCheck.interfaces()
    #expect(interfaces.contains { $0.address == Data([127, 0, 0, 1]) })
    #expect(interfaces.allSatisfy { $0.address.count == 4 || $0.address.count == 16 })
}

@Test func a720_canonicalIPv6() {
    let cases: [(String, String)] = [
        ("fd7a:115c:a1e0:0:0:0:0:1", "fd7a:115c:a1e0::1"),
        ("FD7A:115C:A1E0::AB", "fd7a:115c:a1e0::ab"),
        ("2001:0db8:0000:0000:0000:ff00:0042:8329", "2001:db8::ff00:42:8329"),
        ("2001:db8:0:0:1:0:0:1", "2001:db8::1:0:0:1"),
        ("2001:db8:0:1:1:1:1:1", "2001:db8:0:1:1:1:1:1"),
        ("2001:0:0:1:0:0:0:1", "2001:0:0:1::1"),
        ("0:0:0:0:0:0:0:0", "::"),
        ("0:0:0:0:0:0:0:1", "::1"),
        ("fd7a:115c:a1e0:1:0:0:0:0", "fd7a:115c:a1e0:1::"),
    ]
    for (text, canonical) in cases { #expect(TailnetCheck.canonical(ip(text)) == canonical, "\(text)") }
    #expect(TailnetCheck.canonical(Data([100, 64, 0, 1])) == "100.64.0.1")
    #expect(TailnetCheck.canonical(Data([1, 2, 3, 4, 5])) == nil)
}
