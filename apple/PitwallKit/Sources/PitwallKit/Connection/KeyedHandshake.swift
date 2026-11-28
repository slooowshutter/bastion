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
    /// address, or to a loopback address in a build for the Simulator, and
    /// to nothing else (5.2 step 0):
    ///
    /// - The host of `endpoint` is a tailnet address (`TailnetCheck.address`,
    ///   then `TailnetCheck.isTailnet`): one interface of this device must
    ///   hold a tailnet address (`TailnetCheck.hasTailnetAddress()`, 5.2
    ///   step 0); else it throws `KeyedHandshakeFailure` with the row
    ///   `noTailnet`.
    /// - A loopback address (`TailnetCheck.isLoopback`): dialed with no
    ///   check in a build for the Simulator, and in a test process through
    ///   a debug build (`dialsLoopback`). In every other build it throws the row
    ///   `unreachable`, as a LAN or public address does.
    /// - Anything else, a name such as `localhost` included: throws the row
    ///   `unreachable`. A keyed record always holds an IP literal (5.2 step 3).
    public static func beforeDial(_ endpoint: URL) throws {
        try beforeDial(endpoint, hasTailnet: TailnetCheck.hasTailnetAddress)
    }

    /// `beforeDial` with the check of the interfaces given: `Connection`
    /// passes `KeyedCredentials.hasTailnet`, `PairingSession` its own, tests
    /// their answer. `hasTailnet` is called only for a tailnet host.
    public static func beforeDial(_ endpoint: URL, hasTailnet: () -> Bool) throws {
        try beforeDial(endpoint, hasTailnet: hasTailnet, dialsLoopback: dialsLoopback)
    }

    /// Whether this build dials a loopback endpoint: a build for the
    /// Simulator, or a debug build (the tests run on a Mac in debug and dial
    /// their scripted host on 127.0.0.1). Decided when the code is compiled,
    /// never at run time: a release build of an app refuses loopback, and
    /// nothing in a running process can change that.
    static let dialsLoopback: Bool = {
        #if targetEnvironment(simulator) || DEBUG
            return true
        #else
            return false
        #endif
    }()

    /// `beforeDial` with the rule of the loopback given, for the tests of
    /// both builds.
    static func beforeDial(_ endpoint: URL, hasTailnet: () -> Bool, dialsLoopback: Bool) throws {
        let host = endpoint.host ?? ""
        guard let address = TailnetCheck.address(host) else {
            throw KeyedHandshakeFailure(row: .unreachable, reject: nil, cause: "a keyed dial needs an IP literal, not \"\(host)\"")
        }
        if TailnetCheck.isTailnet(address) {
            guard hasTailnet() else {
                throw KeyedHandshakeFailure(row: .noTailnet, reject: nil, cause: "no interface of this device holds a tailnet address")
            }
            return
        }
        if dialsLoopback, TailnetCheck.isLoopback(host: host) { return }
        throw KeyedHandshakeFailure(row: .unreachable, reject: nil, cause: "a keyed dial goes to a tailnet address, not \(host)")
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
    /// 4. `welcome` whose `host_id` is `credentials.hostID` and whose
    ///    `protocol` is in `protocolMin`...`Limits.protocolVersion`: returns
    ///    it. Another `host_id`: throws `unverified`. A `protocol` outside
    ///    that range (2.2 client rule 1; a keyed device does not exist on
    ///    version 1): throws `unreachable`. A `reject` whose `signature`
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
    ///
    /// When the caller's task is cancelled, the transport is closed and
    /// nothing more is signed or sent; it throws `CancellationError`. The
    /// signature is made off the cooperative pool, so a slow Keychain does
    /// not hold the handshake of another host.
    public static func run(
        on transport: any Transport, credentials: KeyedCredentials, endpoint: URL, sessionID: String, timeout: TimeInterval
    ) async throws -> PWWelcome {
        // `nil` is the end of the time.
        let (results, result) = AsyncStream<Result<PWWelcome, any Error>?>.makeStream()
        // A send or a receive that waits does not end when its task is
        // cancelled, so the first result counts, and a timeout closes the
        // transport, which ends them.
        let worker = Task {
            do {
                result.yield(.success(try await exchange(on: transport, credentials: credentials, endpoint: endpoint, sessionID: sessionID)))
            } catch {
                result.yield(.failure(error))
            }
        }
        let timer = Task {
            try await Task.sleep(for: .seconds(timeout))
            result.yield(nil)
        }
        defer {
            worker.cancel()
            timer.cancel()
        }
        for await one in results {
            guard let one else {
                await transport.close()
                throw KeyedHandshakeFailure(row: .unreachable, reject: nil, cause: "no welcome within \(timeout) seconds of hello")
            }
            return try one.get()
        }
        // No result at all: the caller's task was cancelled. The worker
        // checks for it before it signs or sends; the close ends its wait.
        await transport.close()
        throw CancellationError()
    }

    /// What one `receive` gave.
    private enum Answer {
        case message(PWHostMessage.OneOf_Body)
        /// A frame that is not a message of the host: output, or bytes that do not decode.
        case other(String)
        case end
    }

    private static func receive(_ transport: any Transport) async throws -> Answer {
        guard let frame = try await transport.receive() else { return .end }
        do {
            guard case .message(let message) = try FrameCodec.decodeFromHost(frame), let body = message.body else { return .other("a frame of output") }
            return .message(body)
        } catch {
            return .other("a frame that does not decode: \(error)")
        }
    }

    private static func freshNonce() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<Limits.authNonceBytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    /// 3.2 device rules 2 to 4, with no timeout.
    private static func exchange(on transport: any Transport, credentials: KeyedCredentials, endpoint: URL, sessionID: String) async throws -> PWWelcome {
        // IDs go into signed inputs in lower case (3.3).
        let hostID = credentials.hostID.lowercased()
        let deviceID = credentials.deviceID.lowercased()
        let clientNonce = freshNonce()
        var hello = PWClientMessage()
        hello.hello.protocol = Limits.protocolVersion
        hello.hello.protocolMin = protocolMin
        hello.hello.build = credentials.build
        hello.hello.sessionID = sessionID
        hello.hello.clientNonce = clientNonce
        // Part 20 (CONTRACTS-8.md 20.3): this client answers `speed_probe`.
        hello.hello.echoes = true
        try Task.checkCancellation()
        try await transport.send(try FrameCodec.encode(hello))

        /// Closes at once and sends nothing more: the host proved nothing.
        func unverified(_ cause: String) async -> KeyedHandshakeFailure {
            await transport.close()
            return KeyedHandshakeFailure(row: .unverified, reject: nil, cause: cause)
        }
        func unreachable(_ cause: String) -> KeyedHandshakeFailure {
            KeyedHandshakeFailure(row: .unreachable, reject: nil, cause: cause)
        }

        let challenge: PWKeyChallenge
        switch try await receive(transport) {
        case .end:
            throw unreachable("the host closed before key_challenge")
        case .message(.reject(let reject)):
            guard reject.code == .updateRequired else {
                throw unreachable("a reject \(reject.code) before key_challenge: \(reject.message)")
            }
            // 2.2 client rule 2: no range, or a top below the lowest version that this hello said, is a host too old.
            let hostTooOld = reject.protocolMax == 0 || reject.protocolMax < protocolMin
            throw KeyedHandshakeFailure(
                row: hostTooOld ? .updateHost : .updateThisApp, reject: reject,
                cause: "UPDATE_REQUIRED: the host speaks protocol \(reject.protocolMin) to \(reject.protocolMax): \(reject.message)")
        case .message(.goodbye(let goodbye)):
            throw unreachable("a goodbye \(goodbye.error.code) before key_challenge: \(goodbye.error.message)")
        case .message(.keyChallenge(let frame)):
            challenge = frame
        case .message:
            throw await unverified("the first answer was not key_challenge")
        case .other(let what):
            throw await unverified("the first answer was \(what)")
        }

        // The checks of 3.2 device rule 2, in its order.
        guard challenge.hostKey == credentials.hostKey else { throw await unverified("key_challenge holds another host key") }
        guard challenge.hostID == hostID else { throw await unverified("key_challenge holds another host_id") }
        guard challenge.hostNonce.count == Limits.authNonceBytes else { throw await unverified("key_challenge has a host_nonce of a wrong length") }
        guard (1...Limits.pairAddressesMax).contains(challenge.addresses.count), challenge.addresses.allSatisfy({ $0.count == 4 || $0.count == 16 })
        else { throw await unverified("key_challenge has a bad list of addresses") }
        guard let dialed = TailnetCheck.address(endpoint.host ?? ""), challenge.addresses.contains(dialed) else {
            throw await unverified("the dialed address is not among the signed addresses")
        }
        let hostInput: Data
        do {
            hostInput = try KeyProofs.hostProofInput(hostID: hostID, clientNonce: clientNonce, hostNonce: challenge.hostNonce, addresses: challenge.addresses)
        } catch {
            throw await unverified("key_challenge has a bad list of addresses")
        }
        guard KeyProofs.verify(challenge.signature, of: hostInput, publicKey: credentials.hostKey) else {
            throw await unverified("the host proof does not verify with the pinned key")
        }

        // 3.2 device rule 3: the proof holds the host key that was checked.
        let deviceInput = KeyProofs.deviceProofInput(
            hostID: hostID, hostKey: credentials.hostKey, deviceID: deviceID, clientNonce: clientNonce, hostNonce: challenge.hostNonce)
        let signature: Data
        let keys = credentials.keys
        let account = credentials.account
        try Task.checkCancellation()
        do {
            // `sign` reads the Keychain and may wait: not on the cooperative pool.
            signature = try await Task.detached(priority: .userInitiated) { try keys.sign(deviceInput, account: account) }.value
        } catch DeviceKeysError.noKey {
            throw KeyedHandshakeFailure(row: .keyMissing, reject: nil, cause: "no device key for the host record \(credentials.hostRecordID)")
        } catch {
            throw KeyedHandshakeFailure(row: .secureStorage, reject: nil, cause: "the device key could not sign: \(error)")
        }
        var proof = PWClientMessage()
        proof.keyProof.deviceID = deviceID
        proof.keyProof.signature = signature
        try Task.checkCancellation()
        try await transport.send(try FrameCodec.encode(proof))

        switch try await receive(transport) {
        case .message(.welcome(let welcome)):
            guard welcome.hostID == hostID else { throw await unverified("welcome holds another host_id") }
            guard (protocolMin...Limits.protocolVersion).contains(welcome.protocol) else {
                throw unreachable("a bad handshake: the host chose protocol \(welcome.protocol), outside \(protocolMin) to \(Limits.protocolVersion)")
            }
            return welcome
        case .message(.reject(let reject)):
            let rejectInput = KeyProofs.rejectInput(hostID: hostID, clientNonce: clientNonce, hostNonce: challenge.hostNonce, code: reject.code)
            guard KeyProofs.verify(reject.signature, of: rejectInput, publicKey: credentials.hostKey) else {
                throw unreachable("a reject \(reject.code) after key_proof whose signature does not verify: \(reject.message)")
            }
            let row: HostRow
            switch reject.code {
            case .unknownDevice: row = .unknownDevice
            case .revoked: row = .revoked
            default: row = .refusedUnknownCode
            }
            throw KeyedHandshakeFailure(row: row, reject: reject, cause: "a signed reject \(reject.code): \(reject.message)")
        case .message(.goodbye(let goodbye)):
            throw unreachable("a goodbye \(goodbye.error.code) after key_proof: \(goodbye.error.message)")
        case .message:
            throw unreachable("an answer to key_proof that is not welcome or reject")
        case .other(let what):
            throw unreachable("the answer to key_proof was \(what)")
        case .end:
            throw unreachable("the host closed after key_proof")
        }
    }
}
