import CryptoKit
import Foundation
import Testing

@testable import BastionKit

// Card A720: the branches that refuse and the limits that the acceptance
// tests do not reach.

private let v4 = Data([100, 64, 0, 1])
private let v6 = Data([0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0]) + Data(repeating: 0, count: 9) + Data([1])

private func parse(_ text: String, loopback: Bool = false) -> PairLinkResult {
    guard let url = URL(string: text) else { return .broken }
    return PairLink.parse(url, allowLoopback: loopback)
}

private let rest = "&port=7433&name=home-mac&code=K7QDM2XR9FTP"
private let good = PairLink(host: "100.64.0.1", port: 7433, name: "home-mac", code: "K7QDM2XR9FTP")

@Test func a720_extraAddressBlockLengths() throws {
    #expect(try KeyProofs.addressBlock([v6]) == Data([1, 16]) + v6)
    #expect(throws: KeyProofsError.badAddresses) { try KeyProofs.addressBlock([v4, Data(repeating: 0, count: 17)]) }
    #expect(throws: KeyProofsError.badAddresses) { try KeyProofs.addressBlock([Data(repeating: 0, count: 15)]) }
    #expect(throws: KeyProofsError.badAddresses) { try KeyProofs.addressBlock([Data()]) }
    let nonce = Data(repeating: 1, count: Limits.authNonceBytes)
    #expect(throws: KeyProofsError.badAddresses) {
        try KeyProofs.hostProofInput(hostID: "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5", clientNonce: nonce, hostNonce: nonce, addresses: [])
    }
}

@Test func a720_extraNameBlockAtTheLimit() throws {
    let longest = String(repeating: "m", count: Limits.deviceNameMax)
    #expect(try KeyProofs.nameBlock(longest) == Data([UInt8(Limits.deviceNameMax)]) + Data(longest.utf8))
    #expect(throws: KeyProofsError.badName) { try KeyProofs.nameBlock(longest + "m") }
    #expect(try KeyProofs.nameBlock("") == Data([0]), "the length only: the name rule is nameProblem")
}

@Test func a720_extraUnknownEnumNumbersAreOneByte() {
    let nonce = Data(repeating: 2, count: Limits.authNonceBytes)
    let id = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
    let result = KeyProofs.resultInput(hostID: id, deviceID: id, deviceKey: Data(), clientNonce: nonce, hostNonce: nonce, outcome: .UNRECOGNIZED(9))
    #expect(result.last == 9)
    #expect(result.count == 22 + 36 + 36 + 64 + 1)
    let reject = KeyProofs.rejectInput(hostID: id, clientNonce: nonce, hostNonce: nonce, code: .UNRECOGNIZED(42))
    #expect(reject.last == 42)
    #expect(reject.count == 17 + 36 + 64 + 1)
}

@Test func a720_extraHmacAndSignatureLengths() throws {
    let key = Data(repeating: 3, count: 32)
    let input = Data("input".utf8)
    let mac = KeyProofs.hmac(key: key, input)
    #expect(mac.count == Limits.pairProofBytes)
    #expect(KeyProofs.hmacHolds(mac, key: key, input))
    #expect(!KeyProofs.hmacHolds(mac + Data([0]), key: key, input))
    #expect(!KeyProofs.hmacHolds(Data(), key: key, input))
    #expect(!KeyProofs.hmacHolds(mac, key: Data(repeating: 4, count: 32), input))

    let privateKey = P256.Signing.PrivateKey()
    let publicKey = privateKey.publicKey.x963Representation
    let signature = try privateKey.signature(for: input).rawRepresentation
    #expect(KeyProofs.verify(signature, of: input, publicKey: publicKey))
    #expect(!KeyProofs.verify(signature + Data([0]), of: input, publicKey: publicKey))
    #expect(!KeyProofs.verify(signature, of: input, publicKey: publicKey + Data([0])))
    #expect(!KeyProofs.verify(signature, of: input, publicKey: privateKey.publicKey.rawRepresentation), "64 bytes is not the x963 form")
    #expect(!KeyProofs.verify(signature, of: Data("other".utf8), publicKey: publicKey))
    #expect(!KeyProofs.isValidKey(Data()))
    #expect(!KeyProofs.isValidKey(publicKey + Data([0])))
}

@Test func a720_extraIDsAndHex() {
    #expect(!KeyProofs.isValidID("6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e"), "35 characters")
    #expect(!KeyProofs.isValidID("6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5a"), "37 characters")
    #expect(!KeyProofs.isValidID("6f1c2d3e_4b5a-4c6d-8e7f-90a1b2c3d4e5"), "no dash at 8")
    #expect(!KeyProofs.isValidID("6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4eg"), "not hex")
    #expect(!KeyProofs.isValidID("6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4é"), "not ASCII")
    #expect(KeyProofs.hex(Data([0x00, 0x0f, 0xa0, 0xff])) == "000fa0ff")
    #expect(KeyProofs.hex(Data()) == "")
    #expect(KeyProofs.bytes(hex: "") == Data())
    #expect(KeyProofs.bytes(hex: "0g") == nil)
    #expect(KeyProofs.bytes(hex: "é0") == nil)
    let random = Data((0..<64).map { UInt8($0 * 7 % 256) })
    #expect(KeyProofs.bytes(hex: KeyProofs.hex(random)) == random)
    #expect(KeyProofs.fingerprint(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
}

@Test func a720_extraReadCode() {
    #expect(PairLink.readCode("K7QDM2XR9F\u{DF}") == nil, "a case mapping of another script makes no code")
    #expect(PairLink.readCode("K7QD\tM2XR9FTP") == nil, "a tab is not a space")
    #expect(PairLink.readCode("------------") == nil)
    #expect(PairLink.readCode("oooo-iiii-llll") == "000011111111")
}

@Test func a720_extraLinkLimits() {
    let base = "bastion://pair?v=1&host=100.64.0.1" + rest
    let pad = Limits.pairLinkMaxBytes - base.utf8.count - "&pad=".utf8.count
    #expect(parse(base + "&pad=" + String(repeating: "x", count: pad)) == .link(good))
    #expect(parse(base + "&pad=" + String(repeating: "x", count: pad + 1)) == .broken, "one byte past the limit")

    let name40 = String(repeating: "a", count: Limits.deviceNameMax)
    #expect(parse("bastion://pair?v=1&host=100.64.0.1&port=7433&name=\(name40)&code=K7QDM2XR9FTP")
        == .link(PairLink(host: "100.64.0.1", port: 7433, name: name40, code: "K7QDM2XR9FTP")))
    #expect(parse("bastion://pair?v=1&host=100.64.0.1&port=65535&name=home-mac&code=K7QDM2XR9FTP")
        == .link(PairLink(host: "100.64.0.1", port: 65535, name: "home-mac", code: "K7QDM2XR9FTP")))
    #expect(parse("bastion://pair?v=1&host=100.64.0.1&port=1&name=home-mac&code=K7QDM2XR9FTP")
        == .link(PairLink(host: "100.64.0.1", port: 1, name: "home-mac", code: "K7QDM2XR9FTP")))
}

@Test func a720_extraBrokenForms() {
    let broken: [(String, String)] = [
        ("bastion://pair/x?v=1&host=100.64.0.1" + rest, "a path"),
        ("bastion://pair:80?v=1&host=100.64.0.1" + rest, "a port on the link"),
        ("bastion://pair?v&host=100.64.0.1" + rest, "v with no value"),
        ("bastion://pair?v=1&host" + rest, "host with no value"),
        ("bastion://pair?v=1&host=100.64.0.1&port=07433&name=home-mac&code=K7QDM2XR9FTP", "a port with a leading zero"),
        ("bastion://pair?v=1&host=100.64.0.1&port=%2B7433&name=home-mac&code=K7QDM2XR9FTP", "a port with a sign"),
        ("bastion://pair?v=1&host=100.64.0.1&port=7433&name=%FF&code=K7QDM2XR9FTP", "a name that is not UTF-8"),
        ("bastion://pair?v=1&host=100.64.0.1%00" + rest, "a NUL after the address"),
        ("bastion://pair?v=1&host=100.63.255.255" + rest, "just below the tailnet range"),
        ("bastion://pair?v=1&host=fd7a:115c:a1e1::1" + rest, "just past the IPv6 tailnet range"),
        ("bastion://pair?v=2&v=1&host=100.64.0.1" + rest, "v twice, even with a newer one"),
        ("bastion://pair?v=1&host=127.0.0.1" + rest, "loopback when it is not allowed"),
    ]
    for (text, why) in broken { #expect(parse(text) == .broken, "\(why): \(text)") }
    // An unknown key with a value is ignored.
    #expect(parse("bastion://pair?v=1&flag=x&host=100.64.0.1" + rest) == .link(good))
    // The tailnet edges are links.
    #expect(parse("bastion://pair?v=1&host=100.127.255.255" + rest)
        == .link(PairLink(host: "100.127.255.255", port: 7433, name: "home-mac", code: "K7QDM2XR9FTP")))
    // A loopback host of another form is canonical in the value.
    #expect(parse("bastion://pair?v=1&host=0:0:0:0:0:0:0:1" + rest, loopback: true)
        == .link(PairLink(host: "::1", port: 7433, name: "home-mac", code: "K7QDM2XR9FTP")))
}

@Test func a720_extraNameRuleEdges() {
    #expect(PairLink.nameProblem(String(repeating: "a", count: Limits.deviceNameMax - 1) + "\u{1F600}") == nil)
    #expect(PairLink.nameProblem("\u{0000}") == .forbidden("\u{0000}"))
    #expect(PairLink.cleanName("") == "")
    #expect(PairLink.cleanName("\u{200B}\u{FEFF}") == "")
    #expect(PairLink.cleanName(String(repeating: "m", count: Limits.deviceNameMax)) == String(repeating: "m", count: Limits.deviceNameMax))
    #expect(PairLink.cleanName(String(repeating: "m", count: Limits.deviceNameMax + 1)) == String(repeating: "m", count: Limits.deviceNameMax))
}

@Test func a720_extraAddressForms() {
    for text in ["1.2.3.4\u{0}", "100.64.0.1:7433", "[fd7a:115c:a1e0::1", "fd7a:115c:a1e0::1]", "[]", "[[::1]]", " 100.64.0.1", "::ffff:1.2.3.4x",
                 "1.2.3.4.5"] {
        #expect(TailnetCheck.address(text) == nil, "\(text)")
    }
    #expect(TailnetCheck.isLoopback(host: "127.255.255.255"))
    #expect(!TailnetCheck.isLoopback(host: "[127.0.0.1]"), "brackets are for IPv6 only")
    #expect(!TailnetCheck.isLoopback(host: "::2"))
}

@Test func a720_extraCanonical() {
    func groups(_ values: [UInt16]) -> Data { Data(values.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }) }
    #expect(TailnetCheck.canonical(groups([1, 0, 2, 3, 4, 5, 6, 7])) == "1:0:2:3:4:5:6:7", "one zero group stays")
    #expect(TailnetCheck.canonical(groups([1, 0, 0, 2, 0, 0, 3, 4])) == "1::2:0:0:3:4", "the first of two runs as long")
    #expect(TailnetCheck.canonical(groups([1, 0, 0, 2, 0, 0, 0, 4])) == "1:0:0:2::4", "the longest run")
    #expect(TailnetCheck.canonical(groups([0, 0, 1, 2, 3, 4, 5, 6])) == "::1:2:3:4:5:6")
    #expect(TailnetCheck.canonical(groups([0xabcd, 0x0abc, 0x00ab, 0x000a, 1, 2, 3, 4])) == "abcd:abc:ab:a:1:2:3:4")
    #expect(TailnetCheck.canonical(Data([0, 0, 0, 0])) == "0.0.0.0")
    #expect(TailnetCheck.canonical(Data([255, 255, 255, 255])) == "255.255.255.255")
    #expect(TailnetCheck.canonical(Data()) == nil)
    #expect(TailnetCheck.canonical(Data(repeating: 0, count: 17)) == nil)
}

@Test func a720_extraUtunOnly() {
    typealias Interface = TailnetCheck.Interface
    #expect(!TailnetCheck.hasTailnetAddress(in: [Interface(name: "xutun0", address: v4)]), "the name starts with utun")
    #expect(!TailnetCheck.hasTailnetAddress(in: [Interface(name: "UTUN0", address: v4)]))
    #expect(TailnetCheck.hasTailnetAddress(in: [Interface(name: "utun", address: v6)]))
    #expect(!TailnetCheck.hasTailnetAddress(in: [Interface(name: "utun1", address: Data([100, 128, 0, 1]))]))
    #expect(!TailnetCheck.hasTailnetAddress(in: [Interface(name: "pdp_ip0", address: v6)]))
}

// MARK: - Second round: the findings of CHECK-A720

@Test func a720_extraEnumNumberPast255NeverReadsAsAnother() throws {
    let nonce = Data(repeating: 2, count: Limits.authNonceBytes)
    let id = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
    let privateKey = P256.Signing.PrivateKey()
    let publicKey = privateKey.publicKey.x963Representation
    func result(_ outcome: BNPairOutcome) -> Data {
        KeyProofs.resultInput(hostID: id, deviceID: id, deviceKey: publicKey, clientNonce: nonce, hostNonce: nonce, outcome: outcome)
    }
    func reject(_ code: BNRejectCode) -> Data { KeyProofs.rejectInput(hostID: id, clientNonce: nonce, hostNonce: nonce, code: code) }

    let allowed = try privateKey.signature(for: result(.allowed)).rawRepresentation
    #expect(KeyProofs.verify(allowed, of: result(.allowed), publicKey: publicKey))
    for number in [257, 256, -255, -1] {
        #expect(!KeyProofs.verify(allowed, of: result(.UNRECOGNIZED(number)), publicKey: publicKey), "outcome \(number)")
        #expect(result(.UNRECOGNIZED(number)) != result(.allowed))
    }
    #expect(result(.UNRECOGNIZED(255)).last == 255, "255 still fits 1 byte")

    let code1 = try #require(BNRejectCode(rawValue: 1))
    let signed = try privateKey.signature(for: reject(code1)).rawRepresentation
    #expect(KeyProofs.verify(signed, of: reject(code1), publicKey: publicKey))
    #expect(!KeyProofs.verify(signed, of: reject(.UNRECOGNIZED(257)), publicKey: publicKey))
    #expect(reject(.UNRECOGNIZED(255)).last == 255)
}

@Test func a720_extraReadCodeIsAsciiOnly() {
    // Both upper-case to ASCII letters ("I" and "S"): only the guard refuses them.
    #expect(PairLink.readCode("K7QDM2XR9FT\u{131}") == nil)
    #expect(PairLink.readCode("K7QDM2XR9F\u{17F}P") == nil)
    #expect(PairLink.readCode("K7QDM2XR9FTI") == "K7QDM2XR9FT1")
}

@Test func a720_extraInterfacesHoldIPv6() {
    // macOS gives `lo0` the address ::1; no network is used.
    let loopback6 = Data(repeating: 0, count: 15) + Data([1])
    let all = TailnetCheck.interfaces()
    #expect(all.contains { $0.address == loopback6 })
    #expect(all.contains { $0.address == Data([127, 0, 0, 1]) })
    #expect(all.allSatisfy { $0.address.count == 4 || $0.address.count == 16 })
}

@Test func a720_extraNameBlockCountsScalars() throws {
    // 21 Characters, 42 scalars.
    #expect(throws: KeyProofsError.badName) { try KeyProofs.nameBlock(String(repeating: "e\u{301}", count: 21)) }
    let twenty = String(repeating: "e\u{301}", count: Limits.deviceNameMax / 2)
    #expect(try KeyProofs.nameBlock(twenty) == Data([UInt8(twenty.utf8.count)]) + Data(twenty.utf8))
}

@Test func a720_extraLinkFormsNotNamedAreBroken() {
    let broken: [(String, String)] = [
        ("bastion://u:p@pair?v=1&host=100.64.0.1" + rest, "a user and a password"),
        ("bastion://u@pair?v=1&host=100.64.0.1" + rest, "a user"),
        ("bastion://pair?v=1&host=100.64.0.1" + rest + "#x", "a fragment"),
        ("bastion://pair?v=1&host=100.64.0.1" + rest + "#", "an empty fragment"),
        ("bastion://pair:?v=1&host=100.64.0.1" + rest, "an empty port on the link"),
        ("BASTION://pair?v=1&host=100.64.0.1" + rest, "an upper-case scheme"),
        ("bastion://PAIR?v=1&host=100.64.0.1" + rest, "an upper-case host of the link"),
        ("bastion://pair/?v=1&host=100.64.0.1" + rest, "an empty path"),
        ("bastion://pair?v=1&flag&host=100.64.0.1" + rest, "an unknown key with no value"),
        ("bastion://pair?v=1&flag=&host=100.64.0.1" + rest, "an unknown key with an empty value"),
        ("bastion://pair?v=1&=x&host=100.64.0.1" + rest, "an empty key"),
        ("bastion://pair?v=1&&host=100.64.0.1" + rest, "an empty item"),
        ("bastion://pair?v=1&host=100.64.0.1" + rest + "&", "a trailing &"),
        ("bastion://pair?v=1&flag=%FF&host=100.64.0.1" + rest, "an unknown value that is not UTF-8"),
        ("bastion://pair?v=1&host=::ffff:100.64.0.1" + rest, "an IPv4-mapped address"),
        ("bastion://pair?v=1&host=::ffff:6440:1" + rest, "an IPv4-mapped address in hex"),
    ]
    for (text, why) in broken { #expect(parse(text) == .broken, "\(why): \(text)") }
    #expect(parse("bastion://pair?v=1&host=::ffff:127.0.0.1" + rest, loopback: true) == .broken, "a mapped loopback is not loopback")
}

@Test func a720_extraVersionIsDecoded() {
    #expect(parse("bastion://pair?v=%31&host=100.64.0.1" + rest) == .link(good))
    #expect(parse("bastion://pair?v=%32&host=100.64.0.1" + rest) == .newer)
    #expect(parse("bastion://pair?%76=1&host=100.64.0.1" + rest) == .link(good), "the key is decoded too")
    for v in ["0", "-1", "+1", "%2B1", "01", "1.0", "%30", "%20", "1%20", "%00"] {
        #expect(parse("bastion://pair?v=\(v)&host=100.64.0.1" + rest) == .broken, "v=\(v)")
    }
    // A newer form may hold keys that this form refuses.
    #expect(parse("bastion://pair?v=2&flag&&=x") == .newer)
}

@Test func a720_extraDescriptionHidesTheCode() {
    let texts = [String(describing: good), String(reflecting: good), "\(good)", String(describing: PairLinkResult.link(good)),
                 String(reflecting: PairLinkResult.link(good)), String(describing: [good])]
    var dumped = ""
    dump(good, to: &dumped)
    dump(PairLinkResult.link(good), to: &dumped)
    for text in texts + [dumped] {
        #expect(!text.contains(good.code), "\(text.replacingOccurrences(of: good.code, with: "<leak>"))")
        #expect(text.contains("100.64.0.1"))
    }
}

@Test func a720_extraUrlWritesOnlyAValidValue() {
    #expect(good.url != nil)
    let refused: [(PairLink, String)] = [
        (PairLink(host: "100.64.0.1", port: 7433, name: "n", code: "X&host=1.1.1.1"), "a code that is not one"),
        (PairLink(host: "100.64.0.1", port: 7433, name: "n", code: "k7qd-m2xr-9ftp"), "a code before the reading rule"),
        (PairLink(host: "[fd7a:115c:a1e0::1]", port: 7433, name: "n", code: good.code), "a host in brackets"),
        (PairLink(host: "fd7a:115c:a1e0:0:0:0:0:1", port: 7433, name: "n", code: good.code), "a long IPv6 form"),
        (PairLink(host: "FD7A:115C:A1E0::1", port: 7433, name: "n", code: good.code), "an upper-case IPv6 form"),
        (PairLink(host: "::ffff:100.64.0.1", port: 7433, name: "n", code: good.code), "an IPv4-mapped address"),
        (PairLink(host: "::ffff:6440:1", port: 7433, name: "n", code: good.code), "an IPv4-mapped address in hex"),
        (PairLink(host: "192.168.1.2", port: 7433, name: "n", code: good.code), "not a tailnet address"),
        (PairLink(host: "127.0.0.1", port: 7433, name: "n", code: good.code), "loopback outside the Simulator"),
        (PairLink(host: "home-mac", port: 7433, name: "n", code: good.code), "a name as host"),
        (PairLink(host: "100.64.0.1", port: 0, name: "n", code: good.code), "port 0"),
        (PairLink(host: "100.64.0.1", port: 65536, name: "n", code: good.code), "port 65536"),
        (PairLink(host: "100.64.0.1", port: 7433, name: "", code: good.code), "an empty name"),
        (PairLink(host: "100.64.0.1", port: 7433, name: "a\u{200B}", code: good.code), "a forbidden scalar"),
        (PairLink(host: "100.64.0.1", port: 7433, name: String(repeating: "a", count: Limits.deviceNameMax + 1), code: good.code), "a name over the limit"),
    ]
    for (link, why) in refused { #expect(link.url == nil, "\(why)") }
    let edges = [PairLink(host: "100.64.0.1", port: 1, name: "n", code: good.code), PairLink(host: "100.64.0.1", port: 65535, name: "n", code: good.code),
                 PairLink(host: "100.64.0.1", port: 7433, name: String(repeating: "a", count: Limits.deviceNameMax), code: good.code)]
    for link in edges {
        #expect(link.url.map { PairLink.parse($0, allowLoopback: false) } == .link(link))
    }
}
