import Foundation
import os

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
    /// "Pair again" (5.2 step 6): the proven `pair_pending` comes from
    /// another host than the `firstHostID` of the record. Holds `<name>`
    /// (2.5), cleaned. `pairing.json` already holds that `pair_pending` and
    /// `ends_at`, but no record is written and no key moves until
    /// `confirmOtherHost(true)`. The phone closes its socket while it asks;
    /// after a `welcome` of `finishing` the host may hold the device already,
    /// and the phone still stores nothing before the yes. With no answer by
    /// `ends_at`, the request ends as a "Cancel" does, then row 9.
    case otherHost(String)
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
        self.request = request
        self.makeDialer = makeDialer
        self.file = file
        self.records = records
        self.keys = keys
        self.build = build
        self.colorFor = colorFor
        self.timing = timing
        self.hasTailnet = hasTailnet
        // The state that `start` enters (4.6, "a start of the app").
        state = request.canceling ? .canceling : request.pending == nil ? .dialing : .redialing
        (states, emit) = AsyncStream.makeStream(of: PairingState.self)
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
        // One request at a time (9.2): a request that still lives is
        // forgotten first, so that its key does not stay behind.
        let old: PairingRequest?
        do {
            old = try file.load()
        } catch let error as PairingFileFormatError {
            // `load` moved the file aside; the next forget or paired removes its key.
            logger.error("a request that does not parse is replaced: \(error.description, privacy: .public)")
            old = nil
        }
        if let old { try file.forget(old, keys: keys) }

        let recordID = pairAgainRecordID ?? BastionID.make()
        let pairAgain = pairAgainRecordID != nil
        let account = pairAgain ? "\(recordID).new" : recordID
        let deviceID = BastionID.make()
        let publicKey = try keys.makeKey(account: account)
        do {
            let clientNonce = freshNonce()
            let pairKey = KeyProofs.pairKey(code: code)
            let input = try KeyProofs.requestInput(deviceID: deviceID, kind: .phone, deviceKey: publicKey, clientNonce: clientNonce, name: phoneName)
            let request = PairingRequest(
                recordID: recordID, pairAgain: pairAgain, deviceID: deviceID, kind: .phone, phoneName: phoneName, account: account,
                publicKey: publicKey, shownName: shownName, host: host, port: port, clientNonce: clientNonce,
                proof: KeyProofs.hmac(key: pairKey, input), pairKey: pairKey, writtenAt: now, endsAt: now.addingTimeInterval(Limits.pairOfferTTL))
            try file.save(request)
            return request
        } catch {
            // No file names the new key: take it away again. For "Pair
            // again" it is the ".new" key, never the key of the record.
            do {
                try keys.removeKey(account: account)
            } catch let left {
                logger.error("a key of a request that was not written stays: \(String(describing: left), privacy: .public)")
            }
            throw error
        }
    }

    /// `<name>` of 2.5: `shownName` before a proof; after it,
    /// `PairLink.cleanName` of the `host_name` of the stored `pair_pending`
    /// (the scalars that the name rule forbids removed, then cut to
    /// `Limits.deviceNameMax` characters).
    public var name: String {
        guard let pending = request.pending else { return request.shownName }
        let name = PairLink.cleanName(pending.hostName)
        // Section 1 writes `host` for a name with nothing left, as the record does.
        return name.isEmpty ? "host" : name
    }

    /// Runs the request from the state that its file says (4.6, "a start of
    /// the app"): no stored `pair_pending`: `dialing`; one: `redialing`, or
    /// the last round when `ends_at` has passed; the flag `canceling`:
    /// `canceling`. Then the table of 4.6. A second call while it runs does
    /// nothing.
    public func start() {
        guard !started, !stopped else { return }
        started = true
        Task { await self.submit(.start) }
    }

    /// The owner pressed "Cancel" (4.6): from `dialing`, `redialing` or a
    /// row that keeps: `canceling`; from `waiting`: sends `pair_cancel`,
    /// then `canceling`; from `finishing`: closes and forgets the request.
    /// The flag `canceling` is written first.
    public func cancel() {
        guard !stopped, Self.takesCancel(state) else { return }
        started = true
        // Written before this call returns ("the flag is written first";
        // `a703_cancelWhileDialingCancelsOnHost` reads the file right after
        // the call). A call that cannot await has no other way, so this one
        // small write stays on the actor. While a file or key call runs, the
        // flag waits for it, so two writes of `pairing.json` never race.
        if !busy, !request.canceling { writeCancelFlag(file.markCanceling(_:)) }
        Task { await self.submit(.cancel) }
    }

    /// "Try again" of a row that keeps (1, 2, 3, 12 and 13): dials at once
    /// with the same request; after row 12, one more last round.
    public func tryAgain() {
        guard !stopped, case .row(let row) = state, row.keeps else { return }
        Task { await self.submit(.tryAgain) }
    }

    /// The owner's answer in `otherHost` (5.2 step 6): yes ("Pair") dials
    /// again and goes on, and only then may an `ALLOWED` or a `welcome`
    /// pair; no ("Cancel") ends the request as `cancel` does. The yes is kept
    /// in memory only: a start of the app while a request is held asks again.
    public func confirmOtherHost(_ yes: Bool) {
        guard !stopped, case .otherHost = state else { return }
        Task { await self.submit(.confirm(yes)) }
    }

    /// The app goes to the background (section 10): closes any socket and
    /// keeps `pairing.json`. A new session takes the request up again.
    public func stop() async {
        guard !stopped else { return }
        stopped = true
        stopTimers()
        held = []
        let open = link
        link = nil
        emit.finish()
        if let open {
            open.task.cancel()
            open.outbox?.finish()
            await open.socket.close()
        }
    }

    deinit {
        // A session that is released without `stop` closes its socket and
        // ends its stream, so no reader waits for nothing.
        if let open = link {
            open.task.cancel()
            open.outbox?.finish()
            let socket = open.socket
            Task { await socket.close() }
        }
        for (_, timer) in timers { timer.task.cancel() }
        emit.finish()
    }

    // MARK: - What the session holds

    private static let logger = Logger(subsystem: "bastion", category: "pairing")

    private let emit: AsyncStream<PairingState>.Continuation
    private let makeDialer: @Sendable (URL) -> any TransportDialer
    private let file: PairingFile
    private let records: HostRecordFile
    private let keys: any DeviceKeys
    private let build: String
    private let colorFor: @Sendable ([HostRecord]) -> String
    private let timing: PairingTiming
    private let hasTailnet: @Sendable () -> Bool
    /// For the host log of the keyed `hello`s of this session.
    private let sessionID = BastionID.make()

    private var started = false
    private var stopped = false
    /// The state of the last value of `states`, so that a state is sent once.
    private var announced: PairingState?
    /// `ends_at` has passed: the dial that is open or the next one is the last (4.6).
    private var lastRound = false
    /// The next wait of `timing.reconnectDelays` in `redialing`.
    private var waits = 0
    /// When the socket of `waiting` was proven. The waits start again from
    /// the first one only after it lived `Limits.stableAfter` (CONTRACTS.md 4.4).
    private var waitingSince: Date?
    /// Numbers each link and each timer, so that a late event of one that
    /// ended does nothing.
    private var serial = 0
    /// The one socket of the session: a dial with `pair_request`, or a keyed `hello`.
    private var link: Link?
    private var timers: [Timer: (id: Int, task: Task<Void, Never>)] = [:]
    /// In `canceling`: `pair_cancel` went on this request.
    private var cancelSent = false
    /// In `canceling`: the one keyed `hello` runs.
    private var cancelAsks = false
    /// A file or key call runs off the actor. What comes meanwhile waits in
    /// `held`, so the state changes in the order of the table.
    private var busy = false
    private var held: [Input] = []
    /// "Pair again": whether the proven host is another than the record's
    /// first host; read once, from the records.
    private var otherHostSeen: Bool?
    /// The owner said yes in `otherHost`.
    private var otherHostAllowed = false
    /// What a yes in `otherHost` goes on with.
    private var afterYes = AfterYes.redial
    /// `ends_at` came while the owner was asked: the cancel that follows ends as row 9.
    private var ranOut = false

    /// The end of `canceling`: the first screen, or row 9 for a held request that ran out.
    private var cancelEnd: PairingState { ranOut ? .row(.expired) : .canceled }

    private struct Link: Sendable {
        let id: Int
        let task: Task<Void, Never>
        /// The frames to send after `pair_request`; `nil` for a keyed `hello`.
        let outbox: AsyncStream<Data>.Continuation?
        let socket: Socket
    }

    private enum Timer: Hashable, Sendable {
        /// The limit of one dial, from its start to its first answer.
        case handshake
        /// The next ping in `waiting`.
        case ping
        /// No `pong` this long in `waiting`.
        case pong
        /// `ends_at`; in the last round's `waiting`, the end of that round.
        case deadline
        /// The wait before a dial of `redialing`.
        case wait
        /// `HANDSHAKE_TIMEOUT` since `canceling` began.
        case canceling
    }

    /// What one link gives.
    private enum Event: Sendable {
        case frame(BNHostMessage.OneOf_Body)
        /// A frame that is not a message of the host.
        case other(String)
        /// The host closed.
        case closed
        /// The dial, or the socket, failed.
        case failed(any Error)
        /// The end of a keyed `hello`.
        case keyed(Result<BNWelcome, any Error>)
    }

    /// Everything that can move the table: a call of the owner, a link, a timer.
    private enum Input: Sendable {
        case start
        case cancel
        case tryAgain
        case confirm(Bool)
        case event(Int, Event)
        case timer(Timer, Int)
    }

    private enum AfterYes {
        /// The yes came for a `pair_pending`: dial again, then `waiting`.
        case redial
        /// The yes came for a `welcome` of `finishing`: paired.
        case pair
    }

    /// Why a dial gave no answer.
    private enum DialEnd {
        case noTailnet
        case forbidden
        case unreachable
    }

    // MARK: - The one place where a state changes

    private func enter(_ next: PairingState) {
        state = next
        guard announced != next else { return }
        announced = next
        emit.yield(next)
    }

    // MARK: - One input at a time

    private func submit(_ input: Input) async {
        guard !busy else {
            held.append(input)
            return
        }
        await process(input)
        while !busy, !held.isEmpty {
            await process(held.removeFirst())
        }
    }

    private func process(_ input: Input) async {
        guard !stopped else { return }
        switch input {
        case .start:
            await takeUp()
        case .tryAgain:
            guard case .row(let row) = state, row.keeps else { return }
            waits = 0
            await takeUp()
        case .cancel:
            await canceled()
        case .confirm(let yes):
            await confirmed(yes)
        case .event(let id, let event):
            await received(id, event)
        case .timer(let timer, let id):
            await fire(timer, id)
        }
    }

    /// A call of `PairingFile` or of the keys, on a detached task: a slow
    /// Keychain or disk never holds the actor's thread.
    private func offActor<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async -> Result<T, any Error> {
        busy = true
        defer { busy = false }
        return await Task.detached { Result { try work() } }.value
    }

    // MARK: - The states of 4.6

    /// The take-up of 4.6 ("a start of the app"), after a check that the
    /// key of the request is still there.
    private func takeUp() async {
        let request = request
        let keys = keys
        switch await offActor({ try Self.keyHeld(request, keys: keys) }) {
        case .failure(let error):
            show(.secureStorage, "the key of the request cannot be read: \(String(describing: error))")
        case .success(false):
            // A forget that a crash cut leaves a request with no key: it can never finish.
            await forget(then: .row(.codeGone), "the key of the request is gone")
        case .success(true):
            guard !stopped else { return }
            if self.request.canceling {
                await beginCanceling()
            } else if self.request.pending == nil {
                await beginDialing()
            } else {
                beginRedialing()
            }
        }
    }

    private func beginDialing() async {
        closeLink()
        stopTimers()
        enter(.dialing)
        await openPairDial()
    }

    /// From `dialing` or `redialing`, with the socket that got the proven `pair_pending`.
    private func beginWaiting() {
        stopTimers()
        waitingSince = Date()
        enter(.waiting)
        arm(.ping, after: timing.pingInterval)
        arm(.pong, after: timing.pingTimeout)
        // In the last round the end of `ends_at` is past: that round ends after one more limit of a dial.
        if lastRound {
            arm(.deadline, after: timing.handshakeTimeout)
        } else {
            armDeadline()
        }
    }

    /// The socket of `waiting` ended with no outcome. In the last round
    /// that was the one dial: row 12.
    private func waitingEnded(_ cause: String) {
        Self.logger.info("waiting ended: \(cause, privacy: .public)")
        if lastRound {
            show(.lastRoundUnanswered, "the last round ended with no outcome")
        } else {
            beginRedialing()
        }
    }

    /// Closes any socket, and dials after the next wait.
    private func beginRedialing() {
        closeLink()
        stopTimers()
        // A host that proves itself and closes at once is not dialed in a loop.
        if let since = waitingSince, Date().timeIntervalSince(since) >= Limits.stableAfter { waits = 0 }
        waitingSince = nil
        if Date() >= request.endsAt { lastRound = true }
        enter(.redialing)
        if !lastRound { armDeadline() }
        scheduleDial()
    }

    private func scheduleDial() {
        let delays = timing.reconnectDelays
        let delay = delays.isEmpty ? 0 : delays[min(waits, delays.count - 1)]
        waits += 1
        arm(.wait, after: delay)
    }

    /// A dial of `redialing` ended with no proven `pair_pending`.
    private func redialFailed(_ cause: String) {
        Self.logger.info("a redial ended: \(cause, privacy: .public)")
        closeLink()
        timers[.handshake]?.task.cancel()
        timers[.handshake] = nil
        if lastRound {
            show(.lastRoundUnanswered, cause)
        } else {
            scheduleDial()
        }
    }

    /// A proven `pair_pending` of `dialing` or `redialing`: `waiting`, or
    /// first the question of 5.2 step 6.
    private func proven() async {
        if await needsOwnersYes() {
            holdForYes(.redial)
        } else {
            beginWaiting()
        }
    }

    /// `otherHost`: closes the socket, so that the other Mac cannot allow
    /// while the owner reads the question (4.4: no "Allow" while not connected).
    /// The question lasts until `ends_at`, as every wait of 4.6 ends.
    private func holdForYes(_ next: AfterYes) {
        closeLink()
        stopTimers()
        afterYes = next
        enter(.otherHost(name))
        armDeadline()
    }

    private func confirmed(_ yes: Bool) async {
        guard case .otherHost = state else { return }
        guard yes else {
            await canceled()
            return
        }
        otherHostAllowed = true
        switch afterYes {
        case .redial:
            // The owner acted: the waits start again.
            waits = 0
            beginRedialing()
        case .pair:
            await finishPaired()
        }
    }

    private func beginFinishing() async {
        closeLink()
        stopTimers()
        enter(.finishing)
        await openKeyedHello()
    }

    /// A keyed `hello` of `finishing` ended with no `welcome`.
    private func finishingFailed(_ error: any Error) async {
        let failure = error as? KeyedHandshakeFailure
        Self.logger.info("finishing ended: \(failure?.cause ?? String(describing: error), privacy: .public)")
        switch failure?.row {
        case .unknownDevice?, .revoked?:
            await forget(then: .row(.codeGone), "a signed reject in finishing")
        case .secureStorage?:
            show(.secureStorage, "the device key could not sign")
        default:
            if lastRound {
                show(.lastRoundUnanswered, "finishing failed in the last round")
            } else {
                beginRedialing()
            }
        }
    }

    /// The owner's "Cancel", a no in `otherHost`, or `ends_at` in it.
    private func canceled() async {
        guard Self.takesCancel(state) else { return }
        if !request.canceling {
            let file = file
            let request = request
            let written = await offActor { try file.markCanceling(request) }
            writeCancelFlag { _ in try written.get() }
        }
        guard !stopped else { return }
        switch state {
        case .waiting where link != nil: await beginCanceling(onOpenSocket: true)
        case .finishing: await forget(then: .canceled, "canceled while finishing")
        default: await beginCanceling()
        }
    }

    /// Sets the flag `canceling` with what `write` returns; a write that
    /// fails keeps the flag in memory, and the log has its cause.
    private func writeCancelFlag(_ write: (PairingRequest) throws -> PairingRequest) {
        do {
            request = try write(request)
        } catch {
            Self.logger.error("the flag canceling is not written: \(String(describing: error), privacy: .public)")
            request.canceling = true
        }
    }

    /// `canceling`: on the socket of `waiting` (after `pair_cancel`), or
    /// with one dial of the identical `pair_request`.
    private func beginCanceling(onOpenSocket: Bool = false) async {
        stopTimers()
        cancelSent = false
        cancelAsks = false
        enter(.canceling)
        arm(.canceling, after: timing.handshakeTimeout)
        if onOpenSocket {
            sendCancel()
        } else {
            closeLink()
            await openPairDial()
        }
    }

    /// A `reject`, a failed dial, a closed socket or the end of the time in
    /// `canceling`: one keyed `hello` when a `pair_pending` was proven, else
    /// the request is forgotten.
    private func cancelingEnded(_ cause: String) async {
        Self.logger.info("canceling: \(cause, privacy: .public)")
        closeLink()
        guard request.pending != nil, !cancelAsks else {
            await forget(then: cancelEnd, "canceled")
            return
        }
        cancelAsks = true
        timers[.canceling]?.task.cancel()
        timers[.canceling] = nil
        await openKeyedHello()
    }

    private func sendCancel() {
        guard !cancelSent, let pending = request.pending, let outbox = link?.outbox else { return }
        var message = BNClientMessage()
        let input = KeyProofs.cancelInput(hostID: pending.hostID, deviceID: request.deviceID, clientNonce: request.clientNonce, hostNonce: pending.hostNonce)
        message.pairCancel.proof = KeyProofs.hmac(key: request.pairKey, input)
        do {
            outbox.yield(try FrameCodec.encode(message))
            cancelSent = true
        } catch {
            Self.logger.error("pair_cancel cannot be encoded: \(String(describing: error), privacy: .public)")
        }
    }

    /// Paired (4.7): `PairingFile.paired` writes the record, moves the key
    /// of "Pair again" and removes `pairing.json`.
    private func finishPaired() async {
        closeLink()
        stopTimers()
        let file = file
        let request = request
        let records = records
        let keys = keys
        let colorFor = colorFor
        switch await offActor({ try file.paired(request, records: records, keys: keys, colorFor: colorFor) }) {
        case .success(let record):
            Self.logger.info("paired: the record \(record.id, privacy: .public)")
            enter(.paired(record))
        case .failure(let error as DeviceKeysError):
            // `noKey`: the key of the request is gone, so it can never finish.
            await forget(then: .row(.codeGone), "the key of the request is gone: \(String(describing: error))")
        case .failure(PairingFileError.notProven):
            await provedNothing("an outcome with no proven pair_pending")
        case .failure(let error):
            // `pairing.json` stays: "Try again" or the next start runs 4.7 again.
            show(.secureStorage, "the record or the key could not be written: \(String(describing: error))")
        }
    }

    /// The rule of the state for a frame that proves nothing.
    private func provedNothing(_ cause: String) async {
        switch state {
        case .waiting: waitingEnded(cause)
        case .finishing: await finishingFailed(KeyedHandshakeFailure(row: .unreachable, reject: nil, cause: cause))
        default: await forget(then: cancelEnd, cause)
        }
    }

    /// A row that keeps the request.
    private func show(_ row: PairingRow, _ cause: String) {
        Self.logger.info("row \(row.rawValue, privacy: .public): \(cause, privacy: .public)")
        closeLink()
        stopTimers()
        enter(.row(row))
    }

    /// Forgets the request (4.6), then shows `next`.
    private func forget(then next: PairingState, _ cause: String) async {
        Self.logger.info("the request is forgotten: \(cause, privacy: .public)")
        closeLink()
        stopTimers()
        let file = file
        let request = request
        let keys = keys
        if case .failure(let error) = await offActor({ try file.forget(request, keys: keys) }) {
            Self.logger.error("the request could not be forgotten: \(String(describing: error), privacy: .public)")
        }
        enter(next)
    }

    // MARK: - What arrives

    private func received(_ id: Int, _ event: Event) async {
        guard let link, link.id == id else { return }
        switch state {
        case .dialing: await dialingGot(event)
        case .waiting: await waitingGot(event)
        case .redialing: await redialingGot(event)
        case .finishing: await finishingGot(event)
        case .canceling: await cancelingGot(event)
        case .paired, .row, .canceled, .otherHost: closeLink()
        }
    }

    private func dialingGot(_ event: Event) async {
        switch event {
        case .frame(.pairPending(let frame)):
            guard let pending = proven(frame, stored: nil) else {
                await forget(then: .row(.notTheMac), "a pair_pending failed a check")
                return
            }
            await store(pending)
            guard !stopped else { return }
            await proven()
        case .frame(.reject(let reject)):
            Self.logger.info("a reject \(String(describing: reject.code), privacy: .public): \(reject.message, privacy: .public)")
            switch reject.code {
            case .pairRefused:
                await forget(then: .row(.codeRefused), "PAIR_REFUSED")
            case .updateRequired:
                // 2.2 client rule 2, for the lowest version that pair_request said.
                let hostTooOld = reject.protocolMax == 0 || reject.protocolMax < KeyedHandshake.protocolMin
                await forget(then: .row(hostTooOld ? .hostTooOld : .appTooOld), "UPDATE_REQUIRED")
            default:
                await forget(then: .row(.notTheMac), "a reject that answers no pair_request")
            }
        case .frame(.goodbye(let goodbye)):
            Self.logger.info("a goodbye \(String(describing: goodbye.error.code), privacy: .public): \(goodbye.error.message, privacy: .public)")
            if goodbye.error.code == .badFrame {
                await forget(then: .row(.hostTooOld), "goodbye BAD_FRAME: a host of protocol 1")
            } else {
                show(.unreachable, "a goodbye in dialing")
            }
        case .frame:
            await forget(then: .row(.notTheMac), "a frame that is no answer to pair_request")
        case .other(let what):
            await forget(then: .row(.notTheMac), "the first answer was \(what)")
        case .closed:
            await dialEnded(.unreachable, "the host closed")
        case .failed(let error):
            await dialEnded(Self.dialEnd(error), String(describing: error))
        case .keyed:
            break
        }
    }

    private func waitingGot(_ event: Event) async {
        switch event {
        case .frame(.pong):
            arm(.pong, after: timing.pingTimeout)
        case .frame(.pairResult(let result)) where resultHolds(result):
            switch result.outcome {
            case .allowed: await finishPaired()
            case .denied: await forget(then: .row(.denied), "DENIED")
            case .expired: await forget(then: .row(.expired), "EXPIRED")
            default: await forget(then: .row(.stopped), "the outcome \(result.outcome.rawValue)")
            }
        default:
            waitingEnded(Self.describe(event))
        }
    }

    private func redialingGot(_ event: Event) async {
        switch event {
        case .frame(.pairPending(let frame)):
            guard let stored = request.pending, proven(frame, stored: stored) != nil else {
                redialFailed("a pair_pending that is not the stored one")
                return
            }
            await proven()
        case .frame(.reject(let reject)):
            // Not signed, so it proves nothing: the keyed hello tells (4.6).
            Self.logger.info("a reject \(String(describing: reject.code), privacy: .public) on a redial: \(reject.message, privacy: .public)")
            await beginFinishing()
        default:
            redialFailed(Self.describe(event))
        }
    }

    private func finishingGot(_ event: Event) async {
        guard case .keyed(let result) = event else { return }
        await keyedEnded(result)
    }

    /// The end of the keyed `hello` of `finishing` or of `canceling`.
    private func keyedEnded(_ result: Result<BNWelcome, any Error>) async {
        closeLink()
        switch (state, result) {
        case (.finishing, .success):
            if await needsOwnersYes() {
                holdForYes(.pair)
            } else {
                await finishPaired()
            }
        case (.canceling, .success):
            await pairUnlessUnconfirmed()
        case (.finishing, .failure(let error)):
            await finishingFailed(error)
        case (.canceling, .failure(let error)):
            let cause = (error as? KeyedHandshakeFailure)?.cause ?? String(describing: error)
            await forget(then: cancelEnd, "the keyed hello of canceling ended: \(cause)")
        default:
            break
        }
    }

    /// In `canceling`: paired, unless the host is another than the record's
    /// first host and the owner never said yes. Then nothing is stored.
    private func pairUnlessUnconfirmed() async {
        if await needsOwnersYes() {
            await forget(then: cancelEnd, "canceled: another host, never confirmed")
        } else {
            await finishPaired()
        }
    }

    private func cancelingGot(_ event: Event) async {
        switch event {
        case .frame(.pairPending(let frame)):
            guard let pending = proven(frame, stored: request.pending) else {
                await forget(then: cancelEnd, "a pair_pending failed a check in canceling")
                return
            }
            if request.pending == nil { await store(pending) }
            guard !stopped else { return }
            sendCancel()
        case .frame(.pairResult(let result)):
            if result.outcome == .allowed, resultHolds(result) {
                await pairUnlessUnconfirmed()
            } else {
                await forget(then: cancelEnd, "canceled: the outcome \(result.outcome.rawValue)")
            }
        case .frame(.pong):
            break
        case .frame(.reject(let reject)):
            Self.logger.info("a reject \(String(describing: reject.code), privacy: .public) in canceling: \(reject.message, privacy: .public)")
            await cancelingEnded("a reject")
        case .closed:
            await cancelingEnded("the host closed")
        case .failed(let error):
            await cancelingEnded(String(describing: error))
        case .keyed(let result):
            await keyedEnded(result)
        case .frame, .other:
            await forget(then: cancelEnd, "canceled: \(Self.describe(event))")
        }
    }

    /// A dial gave no answer, or none could be made.
    private func dialEnded(_ end: DialEnd, _ cause: String) async {
        switch state {
        case .dialing:
            switch end {
            case .noTailnet: show(.noTailnet, cause)
            case .forbidden: show(.forbidden, cause)
            case .unreachable: show(.unreachable, cause)
            }
        case .redialing:
            redialFailed(cause)
        case .canceling:
            await cancelingEnded(cause)
        case .waiting:
            waitingEnded(cause)
        case .finishing, .paired, .row, .canceled, .otherHost:
            closeLink()
        }
    }

    private func fire(_ timer: Timer, _ id: Int) async {
        guard timers[timer]?.id == id else { return }
        timers[timer] = nil
        switch (timer, state) {
        case (.handshake, .dialing), (.handshake, .redialing):
            await dialEnded(.unreachable, "no answer within the limit of a dial")
        case (.handshake, .finishing):
            closeLink()
            await finishingFailed(KeyedHandshakeFailure(row: .unreachable, reject: nil, cause: "no welcome within the limit of a dial"))
        case (.handshake, .canceling), (.canceling, .canceling):
            if cancelAsks {
                await forget(then: cancelEnd, "the keyed hello of canceling got no answer")
            } else {
                await cancelingEnded("no answer in time")
            }
        case (.ping, .waiting):
            sendPing()
            arm(.ping, after: timing.pingInterval)
        case (.pong, .waiting):
            waitingEnded("no pong in time: the socket is taken for dead")
        case (.deadline, .waiting):
            if lastRound {
                show(.lastRoundUnanswered, "the last round ended with no outcome")
            } else if Date() < request.endsAt {
                armDeadline()
            } else {
                lastRound = true
                beginRedialing()
            }
        case (.deadline, .redialing):
            if Date() < request.endsAt {
                armDeadline()
            } else {
                lastRound = true
            }
        case (.deadline, .otherHost):
            if Date() < request.endsAt {
                armDeadline()
            } else {
                Self.logger.info("the owner did not answer the question by ends_at")
                ranOut = true
                await canceled()
            }
        case (.wait, .redialing):
            await openPairDial()
        default:
            break
        }
    }

    // MARK: - The checks

    /// The checks of a `pair_pending` of 4.6, in their order, and on a
    /// redial the stored one, byte for byte. The pending, or `nil`.
    private func proven(_ frame: BNPairPending, stored: PairingPending?) -> PairingPending? {
        func refuse(_ check: String) -> PairingPending? {
            Self.logger.notice("a pair_pending fails the check: \(check, privacy: .public)")
            return nil
        }
        guard KeyProofs.isValidID(frame.hostID) else { return refuse("host_id") }
        guard (1...Limits.deviceNameMax).contains(frame.hostName.unicodeScalars.count) else { return refuse("host_name") }
        guard KeyProofs.isValidKey(frame.hostKey) else { return refuse("host_key") }
        guard frame.hostNonce.count == Limits.authNonceBytes else { return refuse("host_nonce") }
        guard (1...Limits.pairAddressesMax).contains(frame.addresses.count), frame.addresses.allSatisfy({ $0.count == 4 || $0.count == 16 }) else {
            return refuse("addresses")
        }
        let input: Data
        do {
            input = try KeyProofs.pendingInput(
                hostID: frame.hostID, hostKey: frame.hostKey, deviceID: request.deviceID, deviceKey: request.publicKey,
                clientNonce: request.clientNonce, hostNonce: frame.hostNonce, expiresMs: frame.expiresMs, addresses: frame.addresses,
                hostName: frame.hostName)
        } catch {
            return refuse("the blocks of the proof")
        }
        guard KeyProofs.hmacHolds(frame.proof, key: request.pairKey, input) else { return refuse("proof") }
        guard let dialed = TailnetCheck.address(request.host), frame.addresses.contains(dialed) else { return refuse("the dialed address") }
        if let stored {
            // The stored proof verifies over this input only when the input is
            // the stored one; both verify, so the two proofs are the same bytes.
            guard frame.hostID == stored.hostID, Array(frame.hostName.utf8) == Array(stored.hostName.utf8), frame.hostKey == stored.hostKey,
                frame.hostNonce == stored.hostNonce, frame.addresses == stored.addresses, frame.expiresMs == stored.expiresMs,
                KeyProofs.hmacHolds(stored.proof, key: request.pairKey, input)
            else { return refuse("the stored pair_pending") }
        }
        return PairingPending(frame)
    }

    /// The signature of `pair_result`, with the host key of the proven `pair_pending`.
    private func resultHolds(_ result: BNPairResult) -> Bool {
        guard let pending = request.pending else { return false }
        let input = KeyProofs.resultInput(
            hostID: pending.hostID, deviceID: request.deviceID, deviceKey: request.publicKey, clientNonce: request.clientNonce,
            hostNonce: pending.hostNonce, outcome: result.outcome)
        let holds = KeyProofs.verify(result.signature, of: input, publicKey: pending.hostKey)
        if !holds { Self.logger.notice("a pair_result whose signature does not verify") }
        return holds
    }

    /// 5.2 step 6: "Pair again", the proven `host_id` is not the
    /// `firstHostID` of the record, and the owner did not say yes yet.
    /// A record with no `firstHostID` has nothing to compare. Records that
    /// cannot be read ask.
    private func needsOwnersYes() async -> Bool {
        guard request.pairAgain, !otherHostAllowed, let pending = request.pending else { return false }
        if let seen = otherHostSeen { return seen }
        let records = records
        let recordID = request.recordID
        let other: Bool
        switch await offActor({ try records.load().first { $0.id == recordID }?.firstHostID }) {
        case .success(let first):
            other = first.map { $0 != pending.hostID } ?? false
        case .failure(let error):
            Self.logger.error("the records cannot be read to compare the host: \(String(describing: error), privacy: .public)")
            other = true
        }
        otherHostSeen = other
        return other
    }

    /// Writes the first proven `pair_pending` and `ends_at` (written once, by `PairingFile`).
    private func store(_ pending: PairingPending) async {
        let now = Date()
        let file = file
        let request = request
        let ttl = timing.offerTTL
        switch await offActor({ try file.storePending(pending, in: request, receivedAt: now, offerTTL: ttl) }) {
        case .success(let next):
            self.request = next
        case .failure(let error):
            // The proof holds: go on with it in memory. A start after a crash
            // dials again, and the host sends the same pair_pending (4.3).
            Self.logger.error("the pair_pending is not written: \(String(describing: error), privacy: .public)")
            self.request.pending = pending
            self.request.endsAt = PairingFile.endsAt(receivedAt: now, hostTimeMs: pending.hostTimeMs, expiresMs: pending.expiresMs, offerTTL: ttl)
        }
    }

    /// True when the key of the request is still there: under its account,
    /// or for "Pair again" after a crash past step 2 of 4.7, under the record ID.
    private static func keyHeld(_ request: PairingRequest, keys: any DeviceKeys) throws -> Bool {
        try keyAccount(request, keys: keys) != nil
    }

    /// The account that holds the key of the request, or `nil`.
    private static func keyAccount(_ request: PairingRequest, keys: any DeviceKeys) throws -> String? {
        let key = try keys.publicKey(account: request.account)
        if key == request.publicKey { return request.account }
        if request.pairAgain, key == nil, try keys.publicKey(account: request.recordID) == request.publicKey { return request.recordID }
        return nil
    }

    // MARK: - Sockets

    /// `beforeDial`, then a dial that sends the identical `pair_request`.
    private func openPairDial() async {
        closeLink()
        guard let endpoint = request.endpoint else {
            await dialEnded(.unreachable, "the request holds no address that makes a URL")
            return
        }
        do {
            try KeyedHandshake.beforeDial(endpoint, hasTailnet: hasTailnet)
        } catch {
            await dialEnded(Self.dialEnd(error), (error as? KeyedHandshakeFailure)?.cause ?? String(describing: error))
            return
        }
        let first: Data
        do {
            first = try FrameCodec.encode(pairRequest())
        } catch {
            await dialEnded(.unreachable, "pair_request cannot be encoded: \(error)")
            return
        }
        serial += 1
        let id = serial
        let socket = Socket()
        let (sending, outbox) = AsyncStream.makeStream(of: Data.self)
        outbox.yield(first)
        let dialer = makeDialer(endpoint)
        let task = Task { [weak self] in
            let transport: any Transport
            do {
                transport = try await dialer.dial()
            } catch {
                await self?.submit(.event(id, .failed(error)))
                return
            }
            guard await socket.opened(transport) else { return }
            Task { [weak self] in
                while true {
                    let event: Event
                    do {
                        guard let frame = try await transport.receive() else {
                            await self?.submit(.event(id, .closed))
                            return
                        }
                        guard let decoded = Self.decode(frame) else { continue }
                        event = decoded
                    } catch {
                        await self?.submit(.event(id, .failed(error)))
                        return
                    }
                    await self?.submit(.event(id, event))
                }
            }
            // A failed send is logged only: the reader sees the end of the
            // socket, after every frame that came before it.
            for await frame in sending {
                guard !Task.isCancelled else { return }
                do {
                    try await transport.send(frame)
                } catch {
                    Self.logger.info("a send failed: \(String(describing: error), privacy: .public)")
                    return
                }
            }
        }
        link = Link(id: id, task: task, outbox: outbox, socket: socket)
        arm(.handshake, after: timing.handshakeTimeout)
    }

    /// One keyed `hello` (3.2) with the host key and `host_id` of the proven
    /// `pair_pending` and the key of the request.
    private func openKeyedHello() async {
        closeLink()
        guard let pending = request.pending, let endpoint = request.endpoint else {
            await keyedEnded(.failure(KeyedHandshakeFailure(row: .unreachable, reject: nil, cause: "no proven pair_pending or no address")))
            return
        }
        do {
            try KeyedHandshake.beforeDial(endpoint, hasTailnet: hasTailnet)
        } catch {
            await keyedEnded(.failure(error))
            return
        }
        serial += 1
        let id = serial
        let socket = Socket()
        let dialer = makeDialer(endpoint)
        let sessionID = sessionID
        let limit = timing.handshakeTimeout
        let request = request
        let keys = keys
        let build = build
        let hasTailnet = hasTailnet
        let task = Task { [weak self] in
            let result: Result<BNWelcome, any Error>
            do {
                // After a crash past step 2 of 4.7 in "Pair again", the key
                // was moved under the record ID already: sign with it there.
                let held = await Task.detached { Result { try Self.keyAccount(request, keys: keys) } }.value
                let account: String
                switch held {
                case .success(let found): account = found ?? request.account
                case .failure(let error):
                    throw KeyedHandshakeFailure(row: .secureStorage, reject: nil, cause: "the key cannot be read: \(String(describing: error))")
                }
                let credentials = KeyedCredentials(
                    deviceID: request.deviceID, build: build, hostRecordID: request.recordID, account: account, hostID: pending.hostID,
                    hostKey: pending.hostKey, keys: keys, hasTailnet: hasTailnet)
                let transport = try await dialer.dial()
                guard await socket.opened(transport) else { return }
                result = .success(
                    try await KeyedHandshake.run(on: transport, credentials: credentials, endpoint: endpoint, sessionID: sessionID, timeout: limit))
                // The record's own `Connection` connects after 4.7: this socket was only the answer.
                await socket.close()
            } catch {
                result = .failure(error)
            }
            await self?.submit(.event(id, .keyed(result)))
        }
        link = Link(id: id, task: task, outbox: nil, socket: socket)
        arm(.handshake, after: timing.handshakeTimeout)
    }

    private func pairRequest() -> BNClientMessage {
        var message = BNClientMessage()
        message.pairRequest.protocol = Limits.protocolVersion
        // A pairing does not exist on version 1, as a keyed device does not (2.3).
        message.pairRequest.protocolMin = KeyedHandshake.protocolMin
        message.pairRequest.build = build
        message.pairRequest.deviceID = request.deviceID
        message.pairRequest.name = request.phoneName
        message.pairRequest.kind = request.kind
        message.pairRequest.publicKey = request.publicKey
        message.pairRequest.clientNonce = request.clientNonce
        message.pairRequest.proof = request.proof
        return message
    }

    private func sendPing() {
        var message = BNClientMessage()
        message.ping.nonce = UInt64.random(in: 1...UInt64.max)
        do {
            link?.outbox?.yield(try FrameCodec.encode(message))
        } catch {
            Self.logger.error("a ping cannot be encoded: \(String(describing: error), privacy: .public)")
        }
    }

    private func closeLink() {
        guard let open = link else { return }
        link = nil
        open.task.cancel()
        open.outbox?.finish()
        Task { await open.socket.close() }
    }

    // MARK: - Timers

    /// `ends_at`, at most `Limits.pairOfferTTL` ahead: a damaged file can
    /// hold any finite time, and the timer checks again when it fires.
    private func armDeadline() {
        arm(.deadline, after: min(request.endsAt.timeIntervalSinceNow, Limits.pairOfferTTL))
    }

    private func arm(_ timer: Timer, after seconds: TimeInterval) {
        timers[timer]?.task.cancel()
        serial += 1
        let id = serial
        let task = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0, seconds)))
            } catch {
                return  // Disarmed.
            }
            await self?.submit(.timer(timer, id))
        }
        timers[timer] = (id, task)
    }

    private func stopTimers() {
        for (_, timer) in timers { timer.task.cancel() }
        timers = [:]
    }

    // MARK: - Helpers

    /// The states in which "Cancel" moves the request (4.6, 5.2 step 6).
    private static func takesCancel(_ state: PairingState) -> Bool {
        switch state {
        case .dialing, .redialing, .waiting, .finishing, .otherHost: return true
        case .row(let row): return row.keeps
        case .paired, .canceled, .canceling: return false
        }
    }

    private static func decode(_ frame: Data) -> Event? {
        do {
            switch try FrameCodec.decodeFromHost(frame) {
            case .message(let message):
                // 2.5: a message with no body is dropped.
                return message.body.map(Event.frame)
            case .output:
                return .other("a frame of output")
            }
        } catch FrameError.noBody {
            return nil
        } catch {
            return .other("a frame that does not decode: \(error)")
        }
    }

    private static func dialEnd(_ error: any Error) -> DialEnd {
        if let failure = error as? KeyedHandshakeFailure, failure.row == .noTailnet { return .noTailnet }
        if let transport = error as? TransportError, transport == .httpStatus(403) { return .forbidden }
        return .unreachable
    }

    private static func describe(_ event: Event) -> String {
        switch event {
        // Only the name of the arm: the fields can hold proofs and nonces.
        case .frame(let body): return "a frame \(Mirror(reflecting: body).children.first?.label ?? "of another kind")"
        case .other(let what): return what
        case .closed: return "the host closed"
        case .failed(let error): return String(describing: error)
        case .keyed: return "the end of a keyed hello"
        }
    }

    private static func freshNonce() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<Limits.authNonceBytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}

/// The transport of one link, closed once: a close that comes before the
/// dial ends closes the transport as soon as it opens.
private actor Socket {
    private var transport: (any Transport)?
    private var closed = false

    /// False when the link was closed while it dialed: the transport is closed.
    func opened(_ transport: any Transport) async -> Bool {
        guard !closed else {
            await transport.close()
            return false
        }
        self.transport = transport
        return true
    }

    func close() async {
        closed = true
        let open = transport
        transport = nil
        await open?.close()
    }
}
