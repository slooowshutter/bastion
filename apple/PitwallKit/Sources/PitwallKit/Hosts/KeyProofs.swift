import CryptoKit
import Foundation

// Card A720 (lead). The exact bytes of CONTRACTS-7.md 3.3, the pair key,
// the HMACs and the P-256 checks, on the phone. CryptoKit only. Tested
// against `tests/fixtures/keys/vectors.json`, which neither side makes.

/// An input of 3.3 that cannot be built: a block breaks its rule.
public enum KeyProofsError: Error, Equatable, Sendable {
    /// The addresses are not 1 to `Limits.pairAddressesMax` entries of 4 or
    /// 16 bytes.
    case badAddresses
    /// The name has more than `Limits.deviceNameMax` characters, so its
    /// UTF-8 bytes may not fit the length byte of `N`.
    case badName
}

/// Every function is pure. A key is its 65 bytes (SEC1 uncompressed), an ID
/// its 36 ASCII bytes, a number big-endian; `A` and `N` are the blocks of 3.3.
public enum KeyProofs {
    /// The pair key: SHA-256 of "pitwall-v2-pair-key" ‖ `code`, 32 bytes.
    /// `code` is a code after the reading rule (`PairLink.readCode`).
    public static func pairKey(code: String) -> Data {
        Data(SHA256.hash(data: domain("pitwall-v2-pair-key") + Data(code.utf8)))
    }

    /// The block `A`: 1 byte, the count; then for each address its length
    /// byte (4 or 16) and its bytes, in the order given.
    public static func addressBlock(_ addresses: [Data]) throws(KeyProofsError) -> Data {
        guard (1...Limits.pairAddressesMax).contains(addresses.count) else { throw .badAddresses }
        var block = Data([UInt8(addresses.count)])
        for address in addresses {
            guard address.count == 4 || address.count == 16 else { throw .badAddresses }
            block.append(UInt8(address.count))
            block.append(address)
        }
        return block
    }

    /// The block `N(name)`: 1 byte, the count of the UTF-8 bytes of `name`;
    /// then those bytes. Throws `badName` for more than
    /// `Limits.deviceNameMax` characters (Unicode scalars). Only the length:
    /// the name rule is `PairLink.nameProblem`. `pendingInput` and
    /// `requestInput` throw the same for their name.
    public static func nameBlock(_ name: String) throws(KeyProofsError) -> Data {
        guard name.unicodeScalars.count <= Limits.deviceNameMax else { throw .badName }
        let bytes = Data(name.utf8)
        // 4 bytes per scalar at most, so 40 scalars fit the length byte; the
        // guard keeps that true if the limit ever grows.
        guard bytes.count <= Int(UInt8.max) else { throw .badName }
        return Data([UInt8(bytes.count)]) + bytes
    }

    /// The request proof input: "pitwall-v2-pair-request" ‖ device_id ‖
    /// kind (1 byte) ‖ device key ‖ client_nonce ‖ `N(name)`.
    public static func requestInput(deviceID: String, kind: PWDeviceKind, deviceKey: Data, clientNonce: Data, name: String) throws(KeyProofsError) -> Data {
        let nameBlock = try nameBlock(name)
        guard let kindByte = byte(kind.rawValue) else { return Data() }
        return domain("pitwall-v2-pair-request") + id(deviceID) + kindByte + deviceKey + clientNonce + nameBlock
    }

    /// The pending proof input: "pitwall-v2-pair-pending" ‖ host_id ‖ host
    /// key ‖ device_id ‖ device key ‖ client_nonce ‖ host_nonce ‖ expires_ms
    /// (8 bytes) ‖ `A` ‖ `N(host_name)`.
    public static func pendingInput(
        hostID: String, hostKey: Data, deviceID: String, deviceKey: Data, clientNonce: Data, hostNonce: Data, expiresMs: UInt64,
        addresses: [Data], hostName: String
    ) throws(KeyProofsError) -> Data {
        let addressBlock = try addressBlock(addresses)
        let nameBlock = try nameBlock(hostName)
        return domain("pitwall-v2-pair-pending") + id(hostID) + hostKey + id(deviceID) + deviceKey + clientNonce + hostNonce
            + bigEndian(expiresMs) + addressBlock + nameBlock
    }

    /// The cancel proof input: "pitwall-v2-pair-cancel" ‖ host_id ‖
    /// device_id ‖ client_nonce ‖ host_nonce.
    public static func cancelInput(hostID: String, deviceID: String, clientNonce: Data, hostNonce: Data) -> Data {
        domain("pitwall-v2-pair-cancel") + id(hostID) + id(deviceID) + clientNonce + hostNonce
    }

    /// The pair result input: "pitwall-v2-pair-result" ‖ host_id ‖ device_id
    /// ‖ device key ‖ client_nonce ‖ host_nonce ‖ outcome (1 byte, the number
    /// of the value, also of a value that this build does not know).
    public static func resultInput(hostID: String, deviceID: String, deviceKey: Data, clientNonce: Data, hostNonce: Data, outcome: PWPairOutcome) -> Data {
        guard let number = byte(outcome.rawValue) else { return Data() }
        return domain("pitwall-v2-pair-result") + id(hostID) + id(deviceID) + deviceKey + clientNonce + hostNonce + number
    }

    /// The host proof input: "pitwall-v2-host-proof" ‖ host_id ‖
    /// client_nonce ‖ host_nonce ‖ `A`.
    public static func hostProofInput(hostID: String, clientNonce: Data, hostNonce: Data, addresses: [Data]) throws(KeyProofsError) -> Data {
        let addressBlock = try addressBlock(addresses)
        return domain("pitwall-v2-host-proof") + id(hostID) + clientNonce + hostNonce + addressBlock
    }

    /// The device proof input: "pitwall-v2-device-proof" ‖ host_id ‖ host
    /// key ‖ device_id ‖ client_nonce ‖ host_nonce.
    public static func deviceProofInput(hostID: String, hostKey: Data, deviceID: String, clientNonce: Data, hostNonce: Data) -> Data {
        domain("pitwall-v2-device-proof") + id(hostID) + hostKey + id(deviceID) + clientNonce + hostNonce
    }

    /// The reject input: "pitwall-v2-reject" ‖ host_id ‖ client_nonce ‖
    /// host_nonce ‖ code (1 byte, the number of the value).
    public static func rejectInput(hostID: String, clientNonce: Data, hostNonce: Data, code: PWRejectCode) -> Data {
        guard let number = byte(code.rawValue) else { return Data() }
        return domain("pitwall-v2-reject") + id(hostID) + clientNonce + hostNonce + number
    }

    /// HMAC-SHA256 of `input` with `key`: 32 bytes.
    public static func hmac(key: Data, _ input: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: input, using: SymmetricKey(data: key)))
    }

    /// True when `mac` is the HMAC-SHA256 of `input` with `key`, checked in
    /// constant time (`isValidAuthenticationCode`). A `mac` of another
    /// length than `Limits.pairProofBytes` is false.
    public static func hmacHolds(_ mac: Data, key: Data, _ input: Data) -> Bool {
        guard mac.count == Limits.pairProofBytes else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: input, using: SymmetricKey(data: key))
    }

    /// True when `signature` (64 bytes, `r ‖ s`) is an ECDSA P-256 SHA-256
    /// signature of `input` by `publicKey` (65 bytes, x963). A key or a
    /// signature of another length, or a key that is not a point of the
    /// curve, is false.
    public static func verify(_ signature: Data, of input: Data, publicKey: Data) -> Bool {
        guard signature.count == Limits.p256SignatureBytes, let key = publicKeyValue(publicKey),
            let value = try? P256.Signing.ECDSASignature(rawRepresentation: signature)
        else { return false }
        return key.isValidSignature(value, for: input)
    }

    /// True for a public key of 65 bytes that is a point of P-256.
    public static func isValidKey(_ publicKey: Data) -> Bool {
        publicKeyValue(publicKey) != nil
    }

    /// True for a lower-case UUID v4 in its 36-character form, exactly as the
    /// host's `is_valid_id`: 36 characters, a dash at 8, 13, 18 and 23, a
    /// `4` at 14, lower-case hex digits elsewhere. The variant nibble (at 19)
    /// is not checked, as the host does not check it.
    public static func isValidID(_ id: String) -> Bool {
        let chars = Array(id.utf8)
        guard chars.count == 36 else { return false }
        for (index, char) in chars.enumerated() {
            switch index {
            case 8, 13, 18, 23: if char != UInt8(ascii: "-") { return false }
            case 14: if char != UInt8(ascii: "4") { return false }
            default: if !isLowerHex(char) { return false }
            }
        }
        return true
    }

    /// The fingerprint of a key: lower-case hex of the SHA-256 of its bytes,
    /// 64 characters.
    public static func fingerprint(_ publicKey: Data) -> String {
        hex(Data(SHA256.hash(data: publicKey)))
    }

    /// Lower-case hex of `bytes`: the form of `HostRecord.hostKey` and of
    /// the pair key in `pairing.json` (9.2).
    public static func hex(_ bytes: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0f)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// The bytes of a hex text of even length, in either case. `nil` for any
    /// other text.
    public static func bytes(hex: String) -> Data? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var out = Data(capacity: chars.count / 2)
        var index = 0
        while index < chars.count {
            guard let high = nibble(chars[index]), let low = nibble(chars[index + 1]) else { return nil }
            out.append(high << 4 | low)
            index += 2
        }
        return out
    }

    // MARK: - The pieces of 3.3, in one place

    /// A domain string: its ASCII bytes with no terminator.
    private static func domain(_ text: StaticString) -> Data {
        text.withUTF8Buffer { Data($0) }
    }

    /// An ID: its 36 ASCII bytes.
    private static func id(_ text: String) -> Data {
        Data(text.utf8)
    }

    /// The 1 byte of the number of an enum value. A number outside 0...255
    /// has no 1-byte form: its low byte would make it read as another value
    /// (257 as 1), so a signature of that value would verify for this one.
    /// It gives an empty input instead, which no side ever signs.
    private static func byte(_ value: Int) -> Data? {
        guard let byte = UInt8(exactly: value) else { return nil }
        return Data([byte])
    }

    private static func bigEndian(_ value: UInt64) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    private static func publicKeyValue(_ bytes: Data) -> P256.Signing.PublicKey? {
        guard bytes.count == Limits.p256PublicKeyBytes else { return nil }
        return try? P256.Signing.PublicKey(x963Representation: bytes)
    }

    private static func isLowerHex(_ char: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(char) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(char)
    }

    private static func nibble(_ char: UInt8) -> UInt8? {
        switch char {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return char - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return char - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return char - UInt8(ascii: "A") + 10
        default: return nil
        }
    }
}
