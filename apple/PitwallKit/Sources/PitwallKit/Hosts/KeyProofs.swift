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
        notBuilt("A720")
    }

    /// The block `A`: 1 byte, the count; then for each address its length
    /// byte (4 or 16) and its bytes, in the order given.
    public static func addressBlock(_ addresses: [Data]) throws(KeyProofsError) -> Data {
        notBuilt("A720")
    }

    /// The block `N(name)`: 1 byte, the count of the UTF-8 bytes of `name`;
    /// then those bytes. Throws `badName` for more than
    /// `Limits.deviceNameMax` characters (Unicode scalars). Only the length:
    /// the name rule is `PairLink.nameProblem`. `pendingInput` and
    /// `requestInput` throw the same for their name.
    public static func nameBlock(_ name: String) throws(KeyProofsError) -> Data {
        notBuilt("A720")
    }

    /// The request proof input: "pitwall-v2-pair-request" ‖ device_id ‖
    /// kind (1 byte) ‖ device key ‖ client_nonce ‖ `N(name)`.
    public static func requestInput(deviceID: String, kind: PWDeviceKind, deviceKey: Data, clientNonce: Data, name: String) throws(KeyProofsError) -> Data {
        notBuilt("A720")
    }

    /// The pending proof input: "pitwall-v2-pair-pending" ‖ host_id ‖ host
    /// key ‖ device_id ‖ device key ‖ client_nonce ‖ host_nonce ‖ expires_ms
    /// (8 bytes) ‖ `A` ‖ `N(host_name)`.
    public static func pendingInput(
        hostID: String, hostKey: Data, deviceID: String, deviceKey: Data, clientNonce: Data, hostNonce: Data, expiresMs: UInt64,
        addresses: [Data], hostName: String
    ) throws(KeyProofsError) -> Data {
        notBuilt("A720")
    }

    /// The cancel proof input: "pitwall-v2-pair-cancel" ‖ host_id ‖
    /// device_id ‖ client_nonce ‖ host_nonce.
    public static func cancelInput(hostID: String, deviceID: String, clientNonce: Data, hostNonce: Data) -> Data {
        notBuilt("A720")
    }

    /// The pair result input: "pitwall-v2-pair-result" ‖ host_id ‖ device_id
    /// ‖ device key ‖ client_nonce ‖ host_nonce ‖ outcome (1 byte, the number
    /// of the value, also of a value that this build does not know).
    public static func resultInput(hostID: String, deviceID: String, deviceKey: Data, clientNonce: Data, hostNonce: Data, outcome: PWPairOutcome) -> Data {
        notBuilt("A720")
    }

    /// The host proof input: "pitwall-v2-host-proof" ‖ host_id ‖
    /// client_nonce ‖ host_nonce ‖ `A`.
    public static func hostProofInput(hostID: String, clientNonce: Data, hostNonce: Data, addresses: [Data]) throws(KeyProofsError) -> Data {
        notBuilt("A720")
    }

    /// The device proof input: "pitwall-v2-device-proof" ‖ host_id ‖ host
    /// key ‖ device_id ‖ client_nonce ‖ host_nonce.
    public static func deviceProofInput(hostID: String, hostKey: Data, deviceID: String, clientNonce: Data, hostNonce: Data) -> Data {
        notBuilt("A720")
    }

    /// The reject input: "pitwall-v2-reject" ‖ host_id ‖ client_nonce ‖
    /// host_nonce ‖ code (1 byte, the number of the value).
    public static func rejectInput(hostID: String, clientNonce: Data, hostNonce: Data, code: PWRejectCode) -> Data {
        notBuilt("A720")
    }

    /// HMAC-SHA256 of `input` with `key`: 32 bytes.
    public static func hmac(key: Data, _ input: Data) -> Data {
        notBuilt("A720")
    }

    /// True when `mac` is the HMAC-SHA256 of `input` with `key`, checked in
    /// constant time (`isValidAuthenticationCode`). A `mac` of another
    /// length than `Limits.pairProofBytes` is false.
    public static func hmacHolds(_ mac: Data, key: Data, _ input: Data) -> Bool {
        notBuilt("A720")
    }

    /// True when `signature` (64 bytes, `r ‖ s`) is an ECDSA P-256 SHA-256
    /// signature of `input` by `publicKey` (65 bytes, x963). A key or a
    /// signature of another length, or a key that is not a point of the
    /// curve, is false.
    public static func verify(_ signature: Data, of input: Data, publicKey: Data) -> Bool {
        notBuilt("A720")
    }

    /// True for a public key of 65 bytes that is a point of P-256.
    public static func isValidKey(_ publicKey: Data) -> Bool {
        notBuilt("A720")
    }

    /// True for a lower-case UUID v4 in its 36-character form, exactly as the
    /// host's `is_valid_id`: 36 characters, a dash at 8, 13, 18 and 23, a
    /// `4` at 14, lower-case hex digits elsewhere. The variant nibble (at 19)
    /// is not checked, as the host does not check it.
    public static func isValidID(_ id: String) -> Bool {
        notBuilt("A720")
    }

    /// The fingerprint of a key: lower-case hex of the SHA-256 of its bytes,
    /// 64 characters.
    public static func fingerprint(_ publicKey: Data) -> String {
        notBuilt("A720")
    }

    /// Lower-case hex of `bytes`: the form of `HostRecord.hostKey` and of
    /// the pair key in `pairing.json` (9.2).
    public static func hex(_ bytes: Data) -> String {
        notBuilt("A720")
    }

    /// The bytes of a hex text of even length, in either case. `nil` for any
    /// other text.
    public static func bytes(hex: String) -> Data? {
        notBuilt("A720")
    }
}
