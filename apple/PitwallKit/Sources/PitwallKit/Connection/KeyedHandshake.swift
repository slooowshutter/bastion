import Foundation

// Card A704 (lead). The keyed handshake of a paired device, its side of
// CONTRACTS-7.md 3.2, the check before each dial, and the rows of 5.3 that a
// paired host shows. `Connection(dialer:keyed:timing:)` calls `beforeDial`
// before each dial and `run` for the handshake; `PairingSession` runs `run`
// for the keyed `hello` of `finishing` (4.6).

/// The rows of CONTRACTS-7.md 5.3 that a paired host shows, with no text.
/// The raw value is the number of the row. The texts are the phone's
/// (`PairingTexts`, card A709).
public enum HostRow: Int, Equatable, Sendable, CaseIterable {
    /// No interface of the phone holds a tailnet address. Stops until "Try again".
    case noTailnet = 2
    /// HTTP 403 at the upgrade. The connection keeps dialing.
    case forbidden = 3
    /// `UPDATE_REQUIRED` that says this app is too old. Stops until "Try again".
    case updateThisApp = 5
    /// `DeviceKeys` threw, except `noKey`. Stops until "Try again".
    case secureStorage = 13
    /// A signed reject with a code that this build does not know.
    case refusedUnknownCode = 15
    /// The host cannot be reached, or the handshake failed as a transport
    /// does. The connection keeps dialing.
    case unreachable = 19
    /// A check of 3.2 device rule 2 or 4 failed: state `unverified`. The
    /// connection keeps dialing.
    case unverified = 20
    /// A signed `UNKNOWN_DEVICE`.
    case unknownDevice = 21
    /// A signed `REVOKED`.
    case revoked = 22
    /// `sign` threw `DeviceKeysError.noKey`: state `keyMissing`.
    case keyMissing = 23
    /// `UPDATE_REQUIRED` that says the host is too old. Stops until "Try again".
    case updateHost = 24
}

/// Why a keyed handshake, or the check before its dial, gave no `welcome`.
/// `Connection` turns `row` into its state: `unverified`, `keyMissing`,
/// `rejected` (with `reject` as `lastReject`), a stop until the owner acts
/// (rows 2 and 13), or a retry (rows 3 and 19).
public struct KeyedHandshakeFailure: Error, Equatable, Sendable {
    public var row: HostRow
    /// The reject that counts (3.2 device rules 2 and 4): `UPDATE_REQUIRED`
    /// before `key_challenge`, or a signed reject after `key_proof`. `nil`
    /// for every other row.
    public var reject: PWReject?
    /// For the log and `Connection.lastFailure`. Never shown as a row: the
    /// phone shows its own fixed texts (2.5).
    public var cause: String

    public init(row: HostRow, reject: PWReject?, cause: String) {
        self.row = row
        self.reject = reject
        self.cause = cause
    }
}

public enum KeyedHandshake {
    /// The lowest version of a keyed `hello`: a keyed device does not exist
    /// on a connection of version 1 (CONTRACTS-7.md 2.3, 2.4).
    public static let protocolMin: UInt32 = 2

    /// 3.2 device rule 1, before each dial. A keyed dial goes to a tailnet
    /// address, or to a loopback address, and to nothing else:
    ///
    /// - The host of `endpoint` is a tailnet address (`TailnetCheck.address`,
    ///   then `TailnetCheck.isTailnet`): one interface of this device must
    ///   hold a tailnet address (`TailnetCheck.hasTailnetAddress()`, 5.2
    ///   step 0); else it throws `KeyedHandshakeFailure` with the row
    ///   `noTailnet`.
    /// - A loopback address (`TailnetCheck.isLoopback`): dialed with no
    ///   check. Only a build for the Simulator, the fixture and the host of
    ///   E711 have one (`PairLink` refuses it in any other build).
    /// - Anything else, a name such as `localhost` included: throws the row
    ///   `unreachable`. A keyed record always holds an IP literal (5.2 step 3).
    public static func beforeDial(_ endpoint: URL) throws {
        try beforeDial(endpoint, hasTailnet: TailnetCheck.hasTailnetAddress)
    }

    /// `beforeDial` with the check of the interfaces given: `Connection`
    /// passes `KeyedCredentials.hasTailnet`, `PairingSession` its own, tests
    /// their answer. `hasTailnet` is called only for a tailnet host.
    public static func beforeDial(_ endpoint: URL, hasTailnet: () -> Bool) throws {
        notBuilt("A704")
    }

    /// The device side of 3.2 on an open transport, after `beforeDial`:
    ///
    /// 1. Sends `hello` { `protocol` `Limits.protocolVersion`, `protocol_min`
    ///    `protocolMin`, `build`, `session_id` `sessionID`, `client_nonce`
    ///    (`Limits.authNonceBytes` fresh random bytes) }, with `device_id`,
    ///    `token` and `resume` empty.
    /// 2. The first answer must be `key_challenge`, `reject` or `goodbye`.
    ///    `reject` `UPDATE_REQUIRED`: throws `updateHost` or `updateThisApp`
    ///    by the range of 2.2, with the reject. Any other `reject`, a
    ///    `goodbye`, or the end of the transport: throws `unreachable`. For
    ///    `key_challenge`, in this order: `host_key` is `credentials.hostKey`
    ///    byte for byte; `host_id` is `credentials.hostID`; `host_nonce` is
    ///    `Limits.authNonceBytes` long; `addresses` holds 1 to
    ///    `Limits.pairAddressesMax` entries of 4 or 16 bytes, and the host
    ///    of `endpoint` (an IP literal) is one of them; the host proof
    ///    (`KeyProofs.hostProofInput`) verifies with the pinned key. A check
    ///    that fails, or a first answer `welcome` or any other frame: closes
    ///    the transport at once, sends nothing more, and throws `unverified`.
    /// 3. Signs the device proof (`KeyProofs.deviceProofInput`, over the
    ///    pinned key) with `credentials.keys` under `credentials.account`.
    ///    `DeviceKeysError.noKey`: throws `keyMissing`. Any other throw:
    ///    throws `secureStorage`, with the error in `cause`. Then sends
    ///    `key_proof` { `device_id`, `signature` } with an empty `resume`.
    /// 4. `welcome` whose `host_id` is `credentials.hostID`: returns it.
    ///    Another `host_id`: throws `unverified`. A `reject` whose `signature`
    ///    verifies with the pinned key over `KeyProofs.rejectInput` for this
    ///    `client_nonce` and `host_nonce`: throws `unknownDevice`, `revoked`
    ///    or `refusedUnknownCode` by its code, with the reject. A reject with
    ///    no signature or one that does not verify, any other frame, a
    ///    `goodbye`, or the end of the transport: throws `unreachable`.
    ///
    /// `timeout` covers the whole exchange, from the send of `hello` to
    /// `welcome`: past it, throws `unreachable`. An error that a `send` or a
    /// `receive` of the transport throws is thrown as it is, so that
    /// `TransportError.httpStatus(403)` reaches the caller (row 3). The
    /// message of a reject or a goodbye goes to `cause` only.
    public static func run(
        on transport: any Transport, credentials: KeyedCredentials, endpoint: URL, sessionID: String, timeout: TimeInterval
    ) async throws -> PWWelcome {
        notBuilt("A704")
    }
}
