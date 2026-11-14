import Foundation

// Card A703 (lead). The phone side of a pairing request (CONTRACTS-7.md 4.3):
// the states of 4.6, the take-up of `pairing.json` at a start, and the rows
// of 5.3 as `PairingRow` values, with no text. The texts are the phone's
// (`PairingTexts`, card A709).

/// The rows of 5.3 that a pairing shows, with no text. The raw value is the
/// number of the row.
public enum PairingRow: Int, Equatable, Sendable, CaseIterable {
    /// The dial failed, no answer in time, or a `goodbye` other than
    /// `BAD_FRAME`, in `dialing`. Keeps.
    case unreachable = 1
    /// No interface of the phone holds a tailnet address. Keeps.
    case noTailnet = 2
    /// HTTP 403 at the upgrade. Keeps.
    case forbidden = 3
    /// A first answer `goodbye` `BAD_FRAME`, or `UPDATE_REQUIRED` that says
    /// the host is too old. Forgets.
    case hostTooOld = 4
    /// `UPDATE_REQUIRED` that says this app is too old. Forgets.
    case appTooOld = 5
    /// `reject` `PAIR_REFUSED` in `dialing`. Forgets.
    case codeRefused = 6
    /// A `pair_pending` that fails a check, or another frame, in `dialing`. Forgets.
    case notTheMac = 7
    /// `DENIED`. Forgets.
    case denied = 8
    /// `EXPIRED`. Forgets.
    case expired = 9
    /// `CANCELED`, or an outcome that the phone does not know. Forgets.
    case stopped = 10
    /// A signed `UNKNOWN_DEVICE` or `REVOKED` in `finishing`. Forgets.
    case codeGone = 11
    /// The last round ended with no answer. Keeps.
    case lastRoundUnanswered = 12
    /// `DeviceKeys` threw, except `noKey`. Keeps.
    case secureStorage = 13

    /// True for a row that keeps `pairing.json` (1, 2, 3, 12 and 13): its
    /// button dials with the same request, and it shows "Cancel".
    public var keeps: Bool {
        switch self {
        case .unreachable, .noTailnet, .forbidden, .lastRoundUnanswered, .secureStorage: return true
        default: return false
        }
    }
}

/// The states of a pairing request (4.6), and its ends.
public enum PairingState: Equatable, Sendable {
    /// The first dial; nothing of the host is stored.
    case dialing
    /// A proven `pair_pending` is stored and a socket is open.
    case waiting
    /// A proven `pair_pending` is stored, and no socket is open.
    case redialing
    /// A keyed `hello` (3.2) with the stored host key and `host_id`.
    case finishing
    /// The owner pressed "Cancel"; the phone tells the host when it can.
    case canceling
    /// Paired (4.7): the record is saved and `pairing.json` is gone. The
    /// screen calls `PhoneModel.add` with it.
    case paired(HostRecord)
    /// A row of 5.3 shows. A row that keeps left `pairing.json`; one that
    /// forgets removed it and the key of the request.
    case row(PairingRow)
    /// The request is forgotten after a "Cancel": the first screen.
    case canceled
}

/// The times of a pairing. The app uses `standard`. Tests use short ones.
public struct PairingTiming: Sendable {
    /// The limit of each dial, from its start to the first answer, and of `canceling`.
    public var handshakeTimeout: TimeInterval
    /// A ping goes this often while the phone waits.
    public var pingInterval: TimeInterval
    /// No `pong` this long in `waiting`: the socket is taken for dead.
    public var pingTimeout: TimeInterval
    /// Waits before each dial in `redialing` and after `finishing`. The last one repeats.
    public var reconnectDelays: [TimeInterval]
    /// The longest wait for an answer of the owner (`ends_at`, 4.6).
    public var offerTTL: TimeInterval

    public static let standard = PairingTiming(
        handshakeTimeout: Limits.handshakeTimeout, pingInterval: Limits.pingInterval, pingTimeout: Limits.pingTimeout,
        reconnectDelays: Limits.reconnectDelays, offerTTL: Limits.pairOfferTTL)

    public init(
        handshakeTimeout: TimeInterval, pingInterval: TimeInterval, pingTimeout: TimeInterval, reconnectDelays: [TimeInterval], offerTTL: TimeInterval
    ) {
        self.handshakeTimeout = handshakeTimeout
        self.pingInterval = pingInterval
        self.pingTimeout = pingTimeout
        self.reconnectDelays = reconnectDelays
        self.offerTTL = offerTTL
    }
}

/// One pairing request, from its first dial to paired or a row of 5.3.
public actor PairingSession {
    /// Every state, in order, from the one of `start`. One reader.
    public nonisolated let states: AsyncStream<PairingState>

    /// The state now.
    public private(set) var state: PairingState

    /// The request as `pairing.json` holds it now.
    public private(set) var request: PairingRequest

    /// A session for `request`, taken from `pairingFile.load()` at a start
    /// of the app, or just made by `makeRequest`. Nothing happens before
    /// `start`.
    ///
    /// - The address has one source, the request: each dial opens
    ///   `makeDialer(request.endpoint)` (`ws://<host>:<port>/v1/socket`, an
    ///   IPv6 host in brackets). `request.host` is the dialed address that
    ///   `pair_pending.addresses` and `key_challenge.addresses` must hold,
    ///   and the record gets that same endpoint (4.7). A request whose
    ///   `endpoint` is `nil` ends as row 1.
    /// - Before each dial, `KeyedHandshake.beforeDial(request.endpoint,
    ///   hasTailnet:)`: with no tailnet address on the phone, row 2 and no
    ///   dial.
    /// - `colorFor` gives the color of a new record (4.7).
    public init(
        request: PairingRequest, makeDialer: @escaping @Sendable (URL) -> any TransportDialer = { WebSocketDialer(url: $0) }, file: PairingFile,
        records: HostRecordFile, keys: any DeviceKeys, build: String, colorFor: @escaping @Sendable ([HostRecord]) -> String,
        timing: PairingTiming = .standard, hasTailnet: @escaping @Sendable () -> Bool = TailnetCheck.hasTailnetAddress
    ) {
        notBuilt("A703")
    }

    /// Makes a request (4.3) and writes it to `file` before anything is
    /// sent: a new record ID (or `pairAgainRecordID`), a device ID (a
    /// lower-case UUID v4), a new key under the record ID (or
    /// "<record id>.new" for "Pair again"), a fresh `client_nonce`, the pair
    /// key of `code` and the request proof over `phoneName`, with the kind
    /// `PHONE`. `code` is a code after `PairLink.readCode`; `host` an IP
    /// literal (5.2 step 3); `shownName` the `<name>` before a proof.
    /// A throw of `keys` is passed on (row 13), and nothing is written.
    public static func makeRequest(
        code: String, phoneName: String, shownName: String, host: String, port: Int, pairAgainRecordID: String?, keys: any DeviceKeys,
        file: PairingFile, now: Date
    ) throws -> PairingRequest {
        notBuilt("A703")
    }

    /// `<name>` of 2.5: `shownName` before a proof; after it,
    /// `PairLink.cleanName` of the `host_name` of the stored `pair_pending`
    /// (the scalars that the name rule forbids removed, then cut to
    /// `Limits.deviceNameMax` characters).
    public var name: String {
        notBuilt("A703")
    }

    /// Runs the request from the state that its file says (4.6, "a start of
    /// the app"): no stored `pair_pending`: `dialing`; one: `redialing`, or
    /// the last round when `ends_at` has passed; the flag `canceling`:
    /// `canceling`. Then the table of 4.6. A second call while it runs does
    /// nothing.
    public func start() {
        notBuilt("A703")
    }

    /// The owner pressed "Cancel" (4.6): from `dialing`, `redialing` or a
    /// row that keeps: `canceling`; from `waiting`: sends `pair_cancel`,
    /// then `canceling`; from `finishing`: closes and forgets the request.
    /// The flag `canceling` is written first.
    public func cancel() {
        notBuilt("A703")
    }

    /// "Try again" of a row that keeps (1, 2, 3, 12 and 13): dials at once
    /// with the same request; after row 12, one more last round.
    public func tryAgain() {
        notBuilt("A703")
    }

    /// The app goes to the background (section 10): closes any socket and
    /// keeps `pairing.json`. A new session takes the request up again.
    public func stop() async {
        notBuilt("A703")
    }
}
