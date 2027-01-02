import Foundation
import os

extension BNPreferClaudeAccount {
    /// Keep every other agent's position and the order of the remaining Claude accounts.
    public var preferredOrder: [BNAgentAccount]? {
        guard BastionID.isValid(organizationID), !organizationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              BastionID.isValid(accountID) else { return nil }
        var ids = Set<String>(), names = Set<String>()
        var positions = [Int]()
        for (index, account) in expectedAccounts.enumerated() {
            guard BastionID.isValid(account.accountID), ids.insert(account.accountID).inserted else { return nil }
            if account.agent == AgentKinds.claude.id {
                let name = account.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !name.isEmpty, names.insert(name).inserted else { return nil }
                positions.append(index)
            }
        }
        guard let chosen = positions.firstIndex(where: { expectedAccounts[$0].accountID == accountID }) else { return nil }
        var order = expectedAccounts
        for index in (0..<chosen).reversed() { order.swapAt(positions[index], positions[index + 1]) }
        return order
    }
}

// Card A4 (lead). One connection to one host, on any transport: the
// handshake, the pings, the positions, resume and the "catching up" mark.
// CONTRACTS.md sections 4, 6.3 and 12.

/// What `hello` needs.
public struct Credentials: Equatable, Sendable {
    public var deviceID: String
    public var token: String
    public var build: String

    public init(deviceID: String, token: String, build: String) {
        self.deviceID = deviceID
        self.token = token
        self.build = build
    }
}

/// What a keyed `hello` needs (CONTRACTS-7.md 9.2): a device that paired by
/// approval proves itself with its device key at every connection (3.2).
public struct KeyedCredentials: Sendable {
    /// The device ID of this phone at this host (a lower-case UUID v4).
    public var deviceID: String
    public var build: String
    /// The ID of the host record, for the log.
    public var hostRecordID: String
    /// The account of the device key in `keys`: the record ID, or
    /// "<record id>.new" for the keyed `hello` of `finishing` in "Pair again".
    public var account: String
    /// The `host_id` that the host must say: the `firstHostID` of the record.
    public var hostID: String
    /// The pinned host key, 65 bytes (SEC1 uncompressed).
    public var hostKey: Data
    public var keys: any DeviceKeys
    /// Whether an interface of this device holds a tailnet address (5.2
    /// step 0), asked by `KeyedHandshake.beforeDial` before each dial to a
    /// tailnet address. The app keeps the default; tests give their answer.
    public var hasTailnet: @Sendable () -> Bool

    public init(
        deviceID: String, build: String, hostRecordID: String, account: String, hostID: String, hostKey: Data, keys: any DeviceKeys,
        hasTailnet: @escaping @Sendable () -> Bool = TailnetCheck.hasTailnetAddress
    ) {
        self.deviceID = deviceID
        self.build = build
        self.hostRecordID = hostRecordID
        self.account = account
        self.hostID = hostID
        self.hostKey = hostKey
        self.keys = keys
        self.hasTailnet = hasTailnet
    }
}

/// The states of CONTRACTS.md section 4.4.
public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case handshaking
    case ready
    /// The host refused. No retry until the owner acts.
    case rejected(BNRejectCode)
    /// Part 7, a keyed connection only: the host failed a check of
    /// CONTRACTS-7.md 3.2 (device rule 2 or 4). The connection keeps dialing
    /// with the waits of CONTRACTS.md 4.4. A token connection never gets here.
    case unverified
    /// Part 7, a keyed connection only: the device key is gone (3.2 device
    /// rule 3). No retry until the owner acts. A token connection never gets here.
    case keyMissing
}

/// What a connection tells the app.
public enum ConnectionEvent: Sendable {
    case state(ConnectionState)
    /// `welcome` arrived.
    case welcome(BNWelcome)
    /// The `host` stream: a reset or an event, in order and with no gap, for
    /// `HostStore.reduce`.
    case host(BNHostMessage)
    /// A terminal view must start again with this size (`resume_reset`).
    case terminalReset(terminalID: String, cols: Int, rows: Int)
    /// Bytes for a terminal view, in order: snapshot bytes, then output.
    case terminalOutput(terminalID: String, bytes: Data)
    /// A terminal stream is behind (`true`) or current (`false`).
    case terminalCatchingUp(terminalID: String, Bool)
    /// The host closed this terminal. Nothing more will come for it.
    case terminalClosed(terminalID: String)
    /// The host ended the stream of a terminal with an error that does not
    /// say that the terminal is gone (any code but `NOT_FOUND`). The terminal
    /// is still watched, and its stream is behind. The connection subscribes
    /// again one time, and at each new connection. `message` is for people
    /// and logs.
    case terminalStreamFailed(terminalID: String, code: BNErrorCode, message: String)
    /// A notice for the person, for example dropped keys.
    case notice(terminalID: String?, text: String)
}

/// What a connection tells about the chats that the app watches: the
/// `session:` streams of CONTRACTS-3.md section 11.2.
public enum ChatEvent: Sendable {
    /// The stream of a chat starts, or starts again: for `ChatStore.reset`.
    /// The events that follow are those after `reset.seq`.
    case reset(chatID: String, BNSessionReset)
    /// One event of a chat, for `ChatStore.apply`. A stored event (`seq`
    /// above 0) comes one time, in order and with no gap. A transient one
    /// (`seq` 0) comes between them, where the host sent it.
    case event(chatID: String, BNAgentEvent)
    /// The host ended the stream of a chat with an error. `NOT_FOUND`: the
    /// chat does not exist, and it is not watched any more. Any other code:
    /// the chat stays watched, and its stream is subscribed again at the
    /// next connection. `message` is for people and logs.
    case streamFailed(chatID: String, code: BNErrorCode, message: String)
    /// The stream of a chat is behind (`true`) or current (`false`)
    /// (CONTRACTS.md 4.4). While it is behind, what the reader holds may be
    /// old: the phone turns Send and the buttons of an approval off
    /// (CONTRACTS-7.md section 10). It comes only when the state changes:
    /// within one watch, never two `true` or two `false` in a row for a
    /// chat. An `unwatchChat` then a `watchChat` starts a new watch, which
    /// starts with its own `true`.
    ///
    /// `true` comes at `watchChat` (also while the connection is not
    /// ready), when the connection is lost (for each watched chat that was
    /// current), when an event is missing and the stream is subscribed
    /// again, and when the host ended the stream with a code other than
    /// `NOT_FOUND` (before that `streamFailed`). It comes before any event
    /// of the new subscribe. After such a `streamFailed` the chat stays
    /// behind until the next connection, or until the reader unwatches and
    /// watches it again: nothing subscribes it before.
    ///
    /// `false` comes, for each answer of the host:
    /// - A `reset`: the host then replays the stored events up to
    ///   `Chat.last_seq` of the reset. `false` comes right after the event
    ///   with that number, before any later event; at once after the
    ///   `reset` when its `seq` is at that number or past it.
    /// - `resume_current`: at once. This answer carries no number, so the
    ///   stored events above the position of the reader may still follow
    ///   the `false`. A reader that must know compares the `seq` that it
    ///   applied with `Chat.last_seq` of the `host` stream.
    ///
    /// A reset that the host sends by itself (the subscriber was too slow,
    /// CONTRACTS-3.md 11.2 rule 6) to a chat that is current: with a
    /// replay after it, `true` comes before the `reset` and `false` at the
    /// end of the replay, as above; with none, the `reset` comes alone and
    /// the chat stays current. After `unwatchChat`, or a `streamFailed`
    /// with `NOT_FOUND`, nothing more comes for the chat.
    case catchingUp(chatID: String, Bool)
}

/// The times of a connection. The app uses `standard`. Tests use short ones.
/// What the `git:` stream of a watched workspace tells (card A35,
/// CONTRACTS-2.md section 9 and CONTRACTS-6.md 5.4).
public enum GitStreamEvent: Sendable {
    /// The state of the branch, always whole: after a subscribe, and at
    /// each change.
    case state(workspaceID: String, BNGitState)
    /// The host ended the stream (a workspace that is not ready, a project
    /// of a plain folder). The workspace is not watched any more.
    case ended(workspaceID: String, code: BNErrorCode, message: String)
}

/// What the `device` stream of a connection tells (card A406,
/// CONTRACTS-4.md 14.2 and 14.4). Only for a host whose device tool is on
/// (`Connection.setDeviceTool`).
public enum DeviceStreamEvent: Sendable {
    /// The `DeviceReset` of a subscribe: the requests that wait, and the
    /// clock of the host minus the clock of this Mac in seconds, measured
    /// from `Welcome.host_time_ms` at this connect. For
    /// `DeviceRequests.reset`.
    case reset(pending: [BNDeviceRunRequest], hostOffset: TimeInterval)
    /// One `device_event`, for `DeviceRequests.receive`.
    case event(BNDeviceEvent)
    /// The connection that carried the stream ended. For
    /// `DeviceRequests.disconnected`.
    case disconnected
    /// `Welcome.host_id` is not the one that the host record saw first: the
    /// app did not register and did not subscribe. It shows "This host says
    /// it is another host. The device tool is off for it." (14.2 rule 6).
    case otherHost(hostID: String)
    /// The host ended the stream (`stream_error` with `ended`), or refused
    /// `register_device`. `message` is for people and logs.
    case ended(code: BNErrorCode, message: String)
}

/// What the `phone` stream of a connection tells (part 26, CONTRACTS-26.md).
public enum PhoneStreamEvent: Sendable {
    /// The `PhoneReset` of a subscribe: any pending queries waiting for this phone.
    case reset(pending: [BNPhoneQueryRequest], hostOffset: TimeInterval)
    /// One `phone_event` (`request` or `cancelled`).
    case event(BNPhoneEvent)
    /// The connection carrying the `phone` stream ended.
    case disconnected
    /// The host ended the stream or refused `register_phone`.
    case ended(code: BNErrorCode, message: String)
}

/// What the `talk:` stream of one talk tells (card A1101, CONTRACTS-11.md
/// 3.1). After `failed`, `lost` or the event `ended`, nothing more comes and
/// the stream of the talk ends.
public enum TalkStreamEvent: Sendable {
    /// `resume_reset` with `TalkReset`: the part runs.
    case reset(BNTalkReset)
    /// One `TalkEvent` of the part, in order: the agent's audio, a line, an
    /// interruption, an idea saved, or `ended`, the last one.
    case event(BNTalkEvent.OneOf_Event)
    /// The host ended the stream before the reset (`stream_error`): the part
    /// did not start. `message` is for people.
    case failed(code: BNErrorCode, message: String)
    /// The connection ended while the talk ran, or was not ready when the
    /// talk was asked. A talk is never subscribed again by itself: a resume
    /// is always the owner's tap.
    case lost
}

/// One talk on a connection (`Connection.talk`): its events, the mic and Stop.
public struct TalkLink: Sendable {
    /// Every event of the talk, in order. One reader.
    public let events: AsyncStream<TalkStreamEvent>
    /// One `talk_audio` with this PCM on the handle of the talk. It never
    /// waits, so the audio thread calls it; a piece for a talk that ended is
    /// dropped.
    public let send: @Sendable (Data) -> Void
    /// Stop: the stream is unsubscribed and `events` ends.
    public let stop: @Sendable () -> Void
    /// Part 28 (CONTRACTS-28.md 2): done, an empty `talk_audio` after the
    /// pieces sent before it. The host sends the last words, then `ended`.
    public let finish: @Sendable () -> Void

    public init(
        events: AsyncStream<TalkStreamEvent>, send: @escaping @Sendable (Data) -> Void, stop: @escaping @Sendable () -> Void,
        finish: @escaping @Sendable () -> Void = {}
    ) {
        self.events = events
        self.send = send
        self.stop = stop
        self.finish = finish
    }
}

public struct ConnectionTiming: Sendable {
    public var pingInterval: TimeInterval
    public var handshakeTimeout: TimeInterval
    public var probeTimeout: TimeInterval
    /// Waits before each new connection attempt. The last one repeats.
    public var reconnectDelays: [TimeInterval]
    /// A connection that stayed ready this long was a good one: the waits
    /// start again from the first. One that ended sooner goes on with the
    /// next wait, so a host that welcomes and then closes is not dialed in a
    /// loop.
    public var stableAfter: TimeInterval

    public static let standard = ConnectionTiming(
        pingInterval: Limits.pingInterval, handshakeTimeout: Limits.handshakeTimeout, probeTimeout: Limits.probeTimeout,
        reconnectDelays: Limits.reconnectDelays)

    public init(
        pingInterval: TimeInterval, handshakeTimeout: TimeInterval, probeTimeout: TimeInterval, reconnectDelays: [TimeInterval],
        stableAfter: TimeInterval = Limits.stableAfter
    ) {
        self.pingInterval = pingInterval
        self.handshakeTimeout = handshakeTimeout
        self.probeTimeout = probeTimeout
        self.reconnectDelays = reconnectDelays
        self.stableAfter = stableAfter
    }
}

public enum ConnectionError: Error, Equatable {
    /// `stop` was called, or the host refused this client, before the result came.
    case stopped
    case handshakeTimeout
    /// The first frame of the host was not `welcome` or `reject`.
    case badHandshake
    /// `Limits.commandsWaitingMax` commands wait for their result already:
    /// one more would make the host close the connection. Nothing of the
    /// command was sent or kept.
    case tooManyCommands
}

/// One connection to one host. It connects again by itself.
public actor Connection {
    /// What the connection knows about one terminal that the app watches.
    private struct Watch {
        /// `nil`: the app holds no copy, or a snapshot is on its way.
        var cursor: TermCursor?
        /// The epoch of the last reset that this client saw. It stays when
        /// the cursor goes, so input for an old process is known as old also
        /// after a snapshot that was cut.
        var lastEpoch: UInt32?
        /// The handle of this connection. `nil` while the stream has no subscription.
        var handle: UInt16?
        var catchingUp = true
        /// True after the host ended the stream with an error and one new
        /// subscribe went out for it. False again when the stream is current.
        var subscribedAfterFailure = false
        /// After `resume_delta`: current when the cursor reaches this offset.
        var deltaTo: UInt64?
        /// After `resume_reset`: the position that holds once all snapshot bytes arrived.
        var afterSnapshot: TermCursor?
        var snapshotLeft: UInt64 = 0
        var snapshotSeen: UInt64 = 0
        var input = InputQueue()
        var visit: (id: UUID, epoch: UInt32, created: UInt64)?
    }

    /// What the connection knows about one chat that the app watches
    /// (CONTRACTS-3.md section 11.2).
    private struct ChatWatch {
        /// The epoch of the last reset. `nil`: no reset came yet, and the
        /// app holds nothing.
        var epoch: UInt32?
        /// The last stored event that went to the app.
        var cursor = SeqCursor(seq: 0)
        /// The handle of this connection. `nil` while the stream has no subscription.
        var handle: UInt16?
        /// What the reader was told last: `watchChat` tells `true`.
        var catchingUp = true
        /// After a reset: the `last_seq` of its chat, the end of the replay
        /// that follows it. The chat is current when the cursor reaches it.
        var replayEnd: UInt64?
    }

    /// One talk that the app runs on this connection (card A1101).
    private struct TalkWatch {
        /// Its place among the talks of this connection object: a handle is
        /// used again on the next connection, the number never.
        var number: Int
        var emit: AsyncStream<TalkStreamEvent>.Continuation
        /// The pieces of the mic, from the audio thread to the task that sends them.
        var mic: AsyncStream<Data>.Continuation
    }

    private enum VaultWriteError: Error, CustomStringConvertible {
        case offline, unconfirmed

        var description: String {
            switch self {
            case .offline: "The machine is offline. Reconnect and refresh the Vault before making changes."
            case .unconfirmed: "The connection closed before the machine confirmed the change. Refresh the Vault to see whether it was saved."
            }
        }
    }

    private struct PendingCommand {
        /// Its place among all commands of this connection object. Commands
        /// that wait are sent again in this order (CONTRACTS.md section 8.1).
        var number: UInt64
        /// A delayed action could affect a different chat or turn. An unstored SQL query
        /// could run twice. Like Vault writes, these leave no frame to replay.
        enum Delivery {
            case replay(Data)
            case vaultWrite
            case connectionBound
        }
        var delivery: Delivery
        var waiter: CheckedContinuation<BNCommandResult, any Error>
    }

    /// How this connection proves itself: a token (the Mac, the tool) or a
    /// device key (the phone, CONTRACTS-7.md section 3).
    private enum Proof {
        case token(Credentials)
        case keyed(KeyedCredentials)
    }

    private let dialer: any TransportDialer
    private let proof: Proof
    private let timing: ConnectionTiming
    /// Random for each start of the app, for the host log.
    private let sessionID = BastionID.make()

    /// Everything that happens, in order, but the events of the chats
    /// (`chatEvents`). One reader. The reader takes the
    /// bytes of a `terminalOutput` event when it asks for the event after
    /// it. While it does not ask, the connection stops reading its socket at
    /// `Limits.clientOutputHeldBytes` (CONTRACTS.md section 12).
    public nonisolated let events: AsyncStream<ConnectionEvent>
    private let emit: AsyncStream<ConnectionEvent>.Continuation
    private let hold = OutputHold()
    /// The events of the watched chats, in the order of each stream. One
    /// reader, beside the one of `events`.
    // ponytail: this queue has no limit, as the one of `events` has for
    // terminal output. An event is small and a turn is slow next to a
    // terminal. If a view that does not read ever holds too much, stop
    // reading the socket here too.
    public nonisolated let chatEvents: AsyncStream<ChatEvent>
    private let emitChat: AsyncStream<ChatEvent>.Continuation
    /// The states of the watched `git:` streams. One reader.
    public nonisolated let gitEvents: AsyncStream<GitStreamEvent>
    private let emitGit: AsyncStream<GitStreamEvent>.Continuation
    /// The `device` stream of this connection (card A406). One reader.
    public nonisolated let deviceEvents: AsyncStream<DeviceStreamEvent>
    private let emitDevice: AsyncStream<DeviceStreamEvent>.Continuation
    /// The `phone` stream of this connection (part 26, CONTRACTS-26.md). One reader.
    public nonisolated let phoneEvents: AsyncStream<PhoneStreamEvent>
    private let emitPhone: AsyncStream<PhoneStreamEvent>.Continuation

    private var state: ConnectionState = .disconnected

    /// Why the last try to connect failed, for people: the error of the
    /// socket as the system gave it (its domain and code too). `nil` while
    /// ready, and before any failure. Found on 12 Nov: the app showed a grey
    /// menu item and no reason when the 14 did not answer.
    public private(set) var lastFailure: String?
    /// The last `reject` of the host (CONTRACTS-7.md 2.2), set before the
    /// state turns `rejected`. With `UPDATE_REQUIRED` its range says which
    /// side is too old. `nil` again at the next `welcome`.
    public private(set) var lastReject: BNReject?
    /// The protocol version of the connection that is ready: its
    /// `welcome.protocol`, 1 or 2 (CONTRACTS-7.md section 2). `nil` while
    /// not ready. On 1, the caller sends nothing that is new in 2 (2.4).
    public private(set) var connectionVersion: UInt32?
    /// A keyed connection only: the row of CONTRACTS-7.md 5.3 that the last
    /// failure shows (2, 3, 5, 13, 15, 19 to 24). It stays across the dials
    /// that follow, and is `nil` again at `welcome`. Always `nil` for a token
    /// connection.
    public private(set) var hostRow: HostRow?
    private var runner: Task<Void, Never>?
    /// Card A977. The wait of the run loop before its next connection
    /// attempt, while it waits: `dialNow` ends it.
    private var reconnectWait: Task<Void, Never>?
    /// Grows at each `start` and each `stop`. A run loop holds the number of
    /// its start. With an older number it touches nothing that is shared:
    /// a `stop` or a newer `start` owns that now.
    private var runNumber = 0
    /// The transport of the current run loop, from its dial to its end.
    private var transport: (any Transport)?
    /// Frames leave through one queue, so their order is the order of the calls.
    private var outbox: AsyncStream<Data>.Continuation?
    private var writer: Task<Void, Never>?
    private var pinger: Task<Void, Never>?
    /// Grows at each connection. A timer of an old connection sees that it is old.
    private var generation = 0
    private let branchSourceID = UUID()

    /// A handle is used one time in a connection (CONTRACTS.md section 6.2).
    private var nextHandle: UInt16 = 1
    private var handles: [UInt16: String] = [:]
    private var watches: [String: Watch] = [:]
    /// The handles of the `session:` streams, and the watched chats by their ID.
    private var chatHandles: [UInt16: String] = [:]
    private var chats: [String: ChatWatch] = [:]
    /// The watched `git:` streams: the handle of each workspace ID (`nil`
    /// while it has no subscription), and the workspace of each handle.
    private var gits: [String: UInt16?] = [:]
    private var gitHandles: [UInt16: String] = [:]
    private var hostHandle: UInt16?
    private var hostSeq: SeqCursor?
    private var serverCopy: CheckedServerCopy.Source?
    /// The pieces of the mic that may wait for this actor: 2 seconds of
    /// 100 ms. Older ones are dropped: late speech is worse than a gap, as
    /// for the agent's audio (CONTRACTS-11.md 3.4). The number is the lead's
    /// (review of card A1101); the contract has none for the phone.
    private static let micWaiting = 20
    /// The talks that run, by the handle of their `talk:` stream.
    private var talks: [UInt16: TalkWatch] = [:]
    private var talksMade = 0
    private var commands: [String: PendingCommand] = [:]
    private var commandsMade: UInt64 = 0

    /// What `setDeviceTool` asked. `nil`: never called, and the connection
    /// sends nothing of the device tool.
    private var deviceConfig: DeviceConfig?
    /// What this connection did for the device tool so far. `nil` at each
    /// new connection.
    private var deviceHave: DeviceWant?
    /// True while `syncDevice` works through a command.
    private var deviceSyncing = false
    private var deviceHandle: UInt16?
    /// Part 26: Phone Bridge config & state on this connection.
    private var phoneConfig: PhoneBridgeConfig?
    private var phoneHave: PhoneWant?
    private var phoneSyncing = false
    private var phoneHandle: UInt16?
    /// `Welcome.host_id` and the clock of the host minus the clock of this
    /// Mac, both from the `welcome` of this connection.
    private var welcomeHostID = ""
    private var welcomeBuild: String?
    private var supportsTerminals = false
    private var hostOffset: TimeInterval = 0
    private var verifiedOffset: TimeInterval?
    private var unansweredPings = 0
    private var pongCount = 0
    // Measure the most recent probe only. Older replies still count for liveness.
    private var measuredPing: (nonce: UInt64, sent: ContinuousClock.Instant, pauses: Int)?
    private let roundTrip = OSAllocatedUnfairLock<(ms: Int, at: ContinuousClock.Instant, pauses: Int)?>(initialState: nil)

    public static let roundTripChanged = Notification.Name("BastionKit.Connection.roundTripChanged")

    /// Application round trip, including queueing at both ends. Zero means less than a millisecond.
    public nonisolated var roundTripMilliseconds: Int? {
        guard let sample = roundTrip.withLock({ $0 }), sample.pauses == hold.pauses,
              sample.at.duration(to: .now) <= .seconds(timing.pingInterval) else { return nil }
        return sample.ms
    }

    private func publishRoundTrip(_ ms: Int?) {
        let pauses = hold.pauses
        let changed = roundTrip.withLock { previous in
            let old = previous?.ms
            previous = ms.map { ($0, .now, pauses) }
            return ms != nil || old != nil
        }
        if changed {
            Task { @MainActor in
                NotificationCenter.default.post(name: Self.roundTripChanged, object: self)
            }
        }
    }
    /// The pauses of the read loop that the last ping tick knew of.
    private var readPausesAtLastTick = 0

    public init(dialer: any TransportDialer, credentials: Credentials, timing: ConnectionTiming = .standard) {
        self.init(dialer: dialer, proof: .token(credentials), timing: timing)
    }

    /// A keyed connection (CONTRACTS-7.md 9.2): before each dial it calls
    /// `KeyedHandshake.beforeDial` with the endpoint of the dialer, and its
    /// handshake is the one of 3.2. Everything after `welcome` is as for a
    /// token connection.
    public init(dialer: any TransportDialer, keyed: KeyedCredentials, timing: ConnectionTiming = .standard) {
        self.init(dialer: dialer, proof: .keyed(keyed), timing: timing)
    }

    private init(dialer: any TransportDialer, proof: Proof, timing: ConnectionTiming) {
        self.dialer = dialer
        self.proof = proof
        self.timing = timing
        let (queued, emit) = AsyncStream<ConnectionEvent>.makeStream()
        self.emit = emit
        (chatEvents, emitChat) = AsyncStream<ChatEvent>.makeStream()
        (gitEvents, emitGit) = AsyncStream<GitStreamEvent>.makeStream()
        (deviceEvents, emitDevice) = AsyncStream<DeviceStreamEvent>.makeStream()
        (phoneEvents, emitPhone) = AsyncStream<PhoneStreamEvent>.makeStream()
        // The reader pulls each event through the taker, so the connection
        // knows what the reader took. The queue itself has no limit: the
        // read loop stops before it grows.
        let taker = EventTaker(queued, hold: hold)
        events = AsyncStream { await taker.next() }
    }

    // MARK: - What the app calls

    /// Starts to connect, and keeps the connection up until `stop`. After a
    /// `rejected` state, it tries again.
    public func start() {
        guard runner == nil else { return }
        runNumber += 1
        let mine = runNumber
        runner = Task { await self.keepConnected(mine) }
    }

    /// Ends the connection and the attempts. Commands that wait fail with
    /// `stopped`. It returns when the run loop of the last `start` is over,
    /// so nothing of the old connection is left to run.
    public func stop() async {
        let old = runner
        runner = nil
        runNumber += 1
        old?.cancel()
        let transport = endConnection()
        set(.disconnected)
        failCommands()
        // A run loop that waits for the app to take output must end too.
        hold.release()
        // A `receive` that waits does not end when its task is cancelled. Closing the transport ends it.
        await transport?.close()
        // ponytail: this also waits for a dial that is on its way. The local
        // socket answers at once and the WebSocket dial returns at once. A
        // dialer that can wait long needs a way to cancel its dial.
        await old?.value
    }

    /// The commands that wait for their result, sent or not yet: a command
    /// made while the host refuses waits here for the next connection.
    public var waitingCommands: Int { commands.count }

    /// Card A977. "Connect again" of a host that is down: the run loop ends
    /// its wait and tries at once. The commands that wait stay, and nothing
    /// else changes. With no wait on its way it does nothing.
    public func dialNow() {
        reconnectWait?.cancel()
    }

    /// The device tool of this Mac for the host of this connection (card
    /// A406, CONTRACTS-4.md 14.2). The app calls it before `start`, and
    /// again when the owner changes a switch or the name.
    ///
    /// At each connection, after `welcome`:
    /// - `expectedHostID` not empty and not `Welcome.host_id`: nothing is
    ///   sent, `deviceEvents` gets `.otherHost`, and the fact is logged
    ///   (14.2 rule 6). Empty: the first connection of the record; any ID.
    /// - `switches.enabled`: `register_device { name }`, then a subscribe
    ///   to the stream `device` (no position). Its reset gives `.reset`,
    ///   each `device_event` gives `.event`, a `stream_error` with `ended`
    ///   gives `.ended`. No `device` subscribe without a register that
    ///   answered.
    /// - Off: `unregister_device`, and no subscribe (14.2 rule 2), so a
    ///   registration that a lost connection left on the host goes.
    ///
    /// A call while the connection is ready does the same at once: on
    /// registers and subscribes; off unsubscribes and unregisters; a new
    /// name registers again. A `device_event` or a device reset that comes
    /// while the tool is off is dropped. The end of a connection that had
    /// the stream gives `.disconnected`.
    public func setDeviceTool(_ switches: DeviceToolSwitches, name: String, expectedHostID: String) {
        deviceConfig = DeviceConfig(enabled: switches.enabled, name: name, expectedHostID: expectedHostID)
        syncDevice()
    }

    /// Configures Phone Bridge on this connection (part 26, CONTRACTS-26.md).
    /// When enabled, registers this phone with `name` and `capabilities` and
    /// subscribes to the `phone` stream on every ready connection; when off,
    /// unsubscribes and unregisters.
    public func setPhoneBridge(enabled: Bool, name: String, capabilities: [String]) {
        phoneConfig = PhoneBridgeConfig(enabled: enabled, name: name, capabilities: capabilities.sorted())
        syncPhone()
    }

    /// The wake probe of CONTRACTS.md section 4.3: one ping now. With no pong
    /// in `probeTimeout`, the socket is taken for dead.
    public func probe() {
        guard state == .ready else { return }
        let (current, seen, pauses) = (generation, pongCount, hold.pauses)
        sendPing()
        let wait = timing.probeTimeout
        Task {
            try? await Task.sleep(for: .seconds(wait))
            self.dropIfSilent(generation: current, pongsBefore: seen, pausesBefore: pauses)
        }
    }

    /// A Dashboard action or a first message belongs to the connection that showed it.
    public var chatActionGeneration: Int? { state == .ready ? generation : nil }

    /// A lost reply must never replay a grant over a later revocation.
    public func runApprovalModes(_ command: BNCommand.OneOf_Body, generation: Int) async throws -> BNCommandResult {
        switch command {
        case .listApprovalModes, .setApprovalMode: break
        default: throw CommandError(code: .invalidArgument, message: "Choose an approval mode command.")
        }
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        guard chatActionGeneration == generation else { throw ConnectionError.stopped }
        return reply
    }

    /// Settings passes the pinned remote identity, or nil for the local socket.
    /// A draft belongs to the ready connection that supplied its list.
    public func runVaultCommand(
        _ command: BNCommand.OneOf_Body, generation: Int, expectedHostID: String?
    ) async throws -> BNCommandResult {
        switch command {
        case .listVault, .setVaultKey, .removeVaultKey, .listVoiceProviders, .setVoiceProvider, .removeVoiceProvider,
             .readXAccount, .beginXLogin, .finishXLogin, .signOutX:
            break
        case .changeVaultPool(let change):
            if case .configureElevenlabs = change.action, expectedHostID != nil {
                throw CommandError(code: .invalidArgument, message: "Configure ElevenLabs on this Mac.")
            }
        default:
            throw CommandError(code: .invalidArgument, message: "Choose a Vault command.")
        }
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try checkTarget(generation, expectedHostID)
        return reply
    }

    /// The browser callback and any reconnect belong to the same server on the same socket.
    public func runHubCommand(
        _ command: BNCommand.OneOf_Body, generation: Int, expectedHostID: String?
    ) async throws -> BNCommandResult.OneOf_Result {
        let serverID: String
        switch command {
        case .reconnectMcpServer(let request):
            serverID = request.serverID
        case .beginMcpLogin(let request) where request.redirectPort > 0 && UInt16(exactly: request.redirectPort) != nil:
            serverID = request.serverID
        case .finishMcpLogin(let request) where BastionID.isValid(request.flowID):
            serverID = request.serverID
        default:
            throw CommandError(code: .invalidArgument, message: "Invalid MCP server action.")
        }
        guard BastionID.isValid(serverID) else {
            throw CommandError(code: .invalidArgument, message: "Invalid MCP server ID.")
        }
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac refused the MCP server action.")
        }
        if case .beginMcpLogin = command {
            guard case .mcpLogin(let login) = reply.result, BastionID.isValid(login.flowID),
                  !login.authorizeURL.isEmpty else { throw Self.otherKind }
            return .mcpLogin(login)
        }
        guard case .mcpServer(let server) = reply.result,
              server.serverID.utf8.elementsEqual(serverID.utf8) else { throw Self.otherKind }
        return .mcpServer(server)
    }

    /// One owner-selected branch, with all of its chat IDs in the same usage query.
    public func agentBranch(
        _ request: AgentBranchReport.Request, generation: Int, expectedHostID: String
    ) async throws -> AgentBranchReport {
        let report = try await agentUsage(request.query, generation: generation, expectedHostID: expectedHostID)
        guard let value = AgentBranchReport(report, request: request, hostID: expectedHostID) else {
            throw CommandError(code: .failedPrecondition, message: "The agent usage report was incomplete.")
        }
        return value
    }

    /// All selected lead families on a single Mac, observed at one instant.
    public func agentFleet(
        _ request: AgentFleetReport.Request, generation: Int, expectedHostID: String
    ) async throws -> AgentFleetReport {
        guard ChatToolAccess.validID(expectedHostID) else { throw ConnectionError.stopped }
        let report = try await agentUsage(request.query, generation: generation, expectedHostID: expectedHostID)
        guard let value = try AgentFleetReport(report, request: request, hostID: expectedHostID) else {
            throw CommandError(code: .failedPrecondition, message: "The agent usage report was incomplete.")
        }
        return value
    }

    private func agentUsage(_ query: BNUsageQuery?, generation: Int, expectedHostID: String) async throws -> BNUsageReport {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard let query else { throw ConnectionError.stopped }
        let reply = try await enqueue(.usageQuery(query), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "This Mac could not read usage for the selected agents.")
        }
        guard case .usageReport(let report) = reply.result else { throw Self.otherKind }
        return report
    }

    /// One verified chat, bounded to this connection even across a disconnect.
    public func agentTurns(
        _ request: AgentTurnReport.Request, generation: Int, expectedHostID: String
    ) async throws -> AgentTurnReport {
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.usageQuery(request.query), id: BastionID.make(), boundTo: generation)
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            let message = error.code == .invalidArgument
                ? "This Mac does not support detailed turn reports."
                : "This Mac could not read agent usage."
            throw CommandError(code: error.code, message: message)
        }
        guard case .usageReport(let report) = reply.result else { throw Self.otherKind }
        guard let value = AgentTurnReport(report, request: request, hostID: expectedHostID) else {
            throw CommandError(code: .failedPrecondition, message: "The agent usage report was incomplete.")
        }
        return value
    }

    /// Fetch only the ended calls of a turn selected on this host and connection.
    public func agentTurnCalls(
        _ request: AgentTurnCalls.Request, generation: Int, expectedHostID: String
    ) async throws -> AgentTurnCalls {
        guard request.hostID.utf8.elementsEqual(expectedHostID.utf8) else { throw ConnectionError.stopped }
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.usageQuery(request.query), id: BastionID.make(), boundTo: generation)
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            let message = error.code == .invalidArgument
                ? "This Mac does not support recorded tool calls."
                : "This Mac could not read recorded tool calls."
            throw CommandError(code: error.code, message: message)
        }
        guard case .usageReport(let report) = reply.result else { throw Self.otherKind }
        guard let value = AgentTurnCalls(report, request: request) else {
            throw CommandError(code: .failedPrecondition, message: "The tool call report was incomplete.")
        }
        return value
    }

    /// The caller owns the visible selection. This read never watches a chat.
    public func recentToolHistory(
        _ chat: BNChat, generation: Int, expectedHostID: String
    ) async throws -> RecentToolHistory {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard let target = RecentToolHistory.target(chat) else {
            throw CommandError(code: .failedPrecondition, message: "No recorded history is available for this chat.")
        }
        let reply = try await enqueue(.readRecentTools(target), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "This Mac could not read recent calls.")
        }
        guard case .recentTools(let page) = reply.result,
              let history = RecentToolHistory(page, target: target) else {
            throw CommandError(code: .failedPrecondition, message: "Recent calls could not be verified.")
        }
        return history
    }

    /// Read one explicitly selected page without watching the chat or advancing read receipts.
    public func recentTurnHistory(
        _ chat: BNChat, generation: Int, expectedHostID: String
    ) async throws -> RecentTurnHistory {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard let target = RecentTurnHistory.target(chat) else {
            throw CommandError(code: .failedPrecondition, message: "No recorded history is available for this chat.")
        }
        let reply = try await enqueue(.readRecentTurns(target), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "This Mac could not read recent turns.")
        }
        guard case .recentTurns(let page) = reply.result,
              let history = RecentTurnHistory(page, target: target) else {
            throw CommandError(code: .failedPrecondition, message: "Recent turns could not be verified.")
        }
        return history
    }

    /// Instructions are private to the project and the current pairing.
    public func readProjectPrompt(
        _ target: ProjectPromptTarget, generation: Int, expectedHostID: String
    ) async throws -> BNProjectPrompt {
        let reply = try await settingReply(.readProjectPrompt(target.request), generation, expectedHostID, "the project prompt")
        guard case .projectPrompt(let prompt) = reply, target.matches(prompt) else { throw Self.otherKind }
        return prompt
    }

    /// Acknowledge only the checked write. Settings reads the new revision before showing success.
    public func setProjectPrompt(
        _ target: ProjectPromptTarget, replacing previous: BNProjectPrompt, text: String,
        generation: Int, expectedHostID: String
    ) async throws {
        guard target.matches(previous), ProjectPromptTarget.accepts(text),
              !previous.text.utf8.elementsEqual(text.utf8) else {
            throw CommandError(code: .invalidArgument, message: "Review the project prompt before saving.")
        }
        let request = BNSetProjectPrompt.with {
            $0.target = target.request
            $0.expectedRevision = previous.revision
            $0.text = text
        }
        let reply = try await settingReply(.setProjectPrompt(request), generation, expectedHostID, "the project prompt")
        guard case .done(let done) = reply, done.unknownFields.data.isEmpty else { throw Self.otherKind }
    }

    func readClaudeNewChatMode(
        for policy: ClaudePreference, generation: Int, expectedHostID: String
    ) async throws -> BNClaudeNewChatMode {
        guard let request = policy.modeRequest else { throw Self.otherKind }
        let reply = try await settingReply(.readClaudeNewChatMode(request), generation, expectedHostID, "the new chat setting")
        guard case .claudeNewChatMode(let mode) = reply, policy.matchesMode(mode) else { throw Self.otherKind }
        return mode
    }

    func setClaudeNewChatMode(
        _ mode: ClaudeModeEditor.Mode, for policy: ClaudePreference, replacing previous: BNClaudeNewChatMode,
        generation: Int, expectedHostID: String
    ) async throws {
        guard policy.matchesMode(previous), mode.rawValue != previous.mode else {
            throw CommandError(code: .invalidArgument, message: "Check the setting for new chats again.")
        }
        let request = BNSetClaudeNewChatMode.with {
            $0.target = previous.target
            $0.expectedRevision = previous.revision
            $0.mode = mode.rawValue
        }
        let reply = try await settingReply(.setClaudeNewChatMode(request), generation, expectedHostID, "the new chat setting")
        guard case .done(let done) = reply, done.unknownFields.data.isEmpty else { throw Self.otherKind }
    }

    func readResetWindow(
        for policy: ResetDefault, generation: Int, expectedHostID: String
    ) async throws -> ResetWindowEditor.Reading {
        let owner = policy.owner
        guard policy.automatic, Int64(exactly: owner.createdMs) != nil, owner.unknownFields.data.isEmpty else {
            throw CommandError(code: .failedPrecondition, message: "Review the automatic restart setting again.")
        }
        let request = BNReadResetWindow.with {
            $0.organizationID = owner.organizationID
            $0.organizationName = owner.name
            $0.createdMs = owner.createdMs
            $0.expectedContinueAtReset = owner.continueAtReset
        }
        let reply = try await settingReply(.readResetWindow(request), generation, expectedHostID, "the longest wait")
        guard case .resetWindow(let value) = reply,
              let reading = ResetWindowEditor.Reading(value, request: request, hostID: expectedHostID, generation: generation)
        else { throw Self.otherKind }
        return reading
    }

    func setResetWindow(_ window: ResetWindowEditor.Window, replacing previous: ResetWindowEditor.Reading) async throws {
        guard previous.window != window else { throw Self.otherKind }
        let request = BNSetResetWindow.with {
            $0.target = previous.request
            $0.expectedRevision = previous.revision
            $0.window = window.rawValue
        }
        let reply = try await settingReply(.setResetWindow(request), previous.generation, previous.hostID, "the longest wait")
        guard case .done(let done) = reply, done.unknownFields.data.isEmpty else { throw Self.otherKind }
    }

    private func settingReply(
        _ command: BNCommand.OneOf_Body, _ generation: Int, _ host: String, _ setting: String
    ) async throws -> BNCommandResult.OneOf_Result {
        try Task.checkCancellation()
        guard BastionID.isValid(host) else { throw ConnectionError.stopped }
        try checkTarget(generation, host)
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, host)
        guard reply.unknownFields.data.isEmpty, let result = reply.result else { throw Self.otherKind }
        if case .error(let error) = result {
            throw CommandError(code: error.code, message: "This Mac could not confirm \(setting).")
        }
        return result
    }

    /// These commands can contain private owner input or start a new worker. Never replay after a disconnect.
    func chiefWorkReply(_ command: BNCommand.OneOf_Body, generation: Int, host: String) async throws -> BNCommandResult.OneOf_Result {
        switch command {
        case .readChiefWork, .changeChiefRequest, .startReportedPlan, .changeReportedPlan, .resolveWorkerAttempt: break
        default: throw Self.otherKind
        }
        try Task.checkCancellation()
        try checkTarget(generation, host)
        guard BastionID.isValid(host) else { throw ConnectionError.stopped }
        let id = BastionID.make()
        let reply = try await enqueue(command, id: id, boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, host)
        guard reply.commandID == id, reply.unknownFields.data.isEmpty, let result = reply.result else { throw Self.otherKind }
        if case .error(let error) = result {
            guard error.unknownFields.data.isEmpty, error.code != .unspecified else { throw Self.otherKind }
            if case .UNRECOGNIZED = error.code { throw Self.otherKind }
            throw CommandError(code: error.code, message: "The Mac declined the request. Review the current work.")
        }
        return result
    }

    /// This private history belongs to one checked pairing, never to a replacement connection.
    public func chiefAnswers(
        _ window: ChiefAnswerReport.Window, generation: Int, expectedHostID: String
    ) async throws -> ChiefAnswerReport {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard BastionID.isValid(expectedHostID), verifiedOffset != nil else { throw ConnectionError.stopped }
        let id = BastionID.make()
        let reply = try await enqueue(.readChiefAnswers(window.request), id: id, boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.commandID == id, reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result {
            guard error.unknownFields.data.isEmpty, error.code != .unspecified else { throw Self.otherKind }
            if case .UNRECOGNIZED = error.code { throw Self.otherKind }
            throw CommandError(code: error.code, message: "This Mac could not read Chief answers.")
        }
        guard case .chiefAnswers(let answers) = reply.result, let report = ChiefAnswerReport(answers, window: window) else {
            throw Self.otherKind
        }
        return report
    }

    /// A single observation on the selected Mac. The tap time stays on this device.
    public func projectMergeReport(
        project: BNProject, organization: BNOrganization, fromMs: UInt64, throughMs: UInt64,
        generation: Int, expectedHostID: String
    ) async throws -> ProjectMergeReport {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard BastionID.isValid(expectedHostID) else { throw ConnectionError.stopped }
        guard let target = ProjectMergeReport.target(project, organization, fromMs: fromMs, throughMs: throughMs) else {
            throw CommandError(code: .failedPrecondition, message: "Choose an available GitHub project.")
        }
        let reply = try await enqueue(.readProjectMerges(target), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "This Mac could not read GitHub merges.")
        }
        guard case .projectMerges(let page) = reply.result,
              let report = ProjectMergeReport(page, target: target, throughMs: throughMs) else {
            throw CommandError(code: .failedPrecondition, message: "GitHub merges could not be verified.")
        }
        try Task.checkCancellation()
        return report
    }

    /// One displayed chat, bound to this pairing and this connection only.
    public func chatPreview(
        _ chat: BNChat, generation: Int, expectedHostID: String
    ) async throws -> String? {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard let target = BNChatPreview.request(for: chat) else {
            throw CommandError(code: .failedPrecondition, message: "No recorded reply is available for this chat.")
        }
        let reply = try await enqueue(.readChatPreview(target), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "This Mac could not read the recorded reply.")
        }
        guard case .chatPreview(let preview) = reply.result else { throw Self.otherKind }
        return try preview.verifiedLine(for: target)
    }

    /// One explicit read. A preview must not follow the user to another host or session.
    public func agentTurnPreview(
        _ request: AgentTurnCalls.Request, generation: Int, expectedHostID: String
    ) async throws -> AgentTurnPreview {
        guard request.hostID.utf8.elementsEqual(expectedHostID.utf8) else { throw ConnectionError.stopped }
        try checkTarget(generation, expectedHostID)
        guard let target = AgentTurnPreview.target(request) else { throw Self.otherKind }
        let reply = try await enqueue(.readTurnPreview(target), id: BastionID.make(), boundTo: generation)
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "This Mac could not read the recorded turn.")
        }
        guard case .turnPreview(let raw) = reply.result,
              let value = AgentTurnPreview(raw, request: request) else {
            throw CommandError(code: .failedPrecondition, message: "The recorded turn could not be verified.")
        }
        return value
    }

    /// Read only the local refs of the observed workspace on the selected Mac.
    public func branchHistory(
        _ request: BranchHistory.Request, generation: Int, expectedHostID: String
    ) async throws -> BranchHistory {
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.readBranchCommits(request.target), id: BastionID.make(), boundTo: generation)
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            let reason = error.code == .invalidArgument
                ? "This Mac does not support branch history."
                : "This Mac could not verify the current branch."
            throw CommandError(code: error.code, message: reason)
        }
        guard case .branchCommits(let commits) = reply.result else { throw Self.otherKind }
        let known = reply.unknownFields.data.isEmpty && commits.unknownFields.data.isEmpty
        guard let report = try BranchHistory(commits, request: request, hostID: expectedHostID,
                                             checkSource: known ? (branchSourceID, generation) : nil) else {
            throw CommandError(code: .failedPrecondition, message: "The branch history did not match this workspace.")
        }
        return report
    }

    /// A single explicit check for this workspace on the current connection.
    public func readWorkspaceActivity(
        _ request: RecentWorkspaceActivity.Request, generation: Int, expectedHostID: String
    ) async throws -> RecentWorkspaceActivity {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard ChatToolAccess.validID(expectedHostID) else { throw ConnectionError.stopped }
        let id = BastionID.make()
        let reply = try await enqueue(.readWorkspaceActivity(request.target), id: id, boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.commandID == id, reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result {
            guard error.unknownFields.data.isEmpty, error.code != .unspecified else { throw Self.otherKind }
            if case .UNRECOGNIZED = error.code { throw Self.otherKind }
            throw CommandError(code: error.code, message: "This Mac could not verify recent workspace activity.")
        }
        guard let activity = try RecentWorkspaceActivity(reply, request: request, hostID: expectedHostID) else {
            throw Self.otherKind
        }
        try Task.checkCancellation()
        return activity
    }

    /// One on-demand chart for the same Usage period, pairing and connection.
    public func dailyAccountSpend(
        _ request: DailyAccountSpend.Request, generation: Int, expectedHostID: String
    ) async throws -> DailyAccountSpend {
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.usageQuery(request.query), id: BastionID.make(), boundTo: generation)
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The host could not read daily spending.")
        }
        guard case .usageReport(let report) = reply.result else { throw Self.otherKind }
        guard let value = DailyAccountSpend(report, request: request) else {
            throw CommandError(code: .failedPrecondition, message: "The host did not return a complete daily spending report.")
        }
        return value
    }

    /// Compare only the recorded model charges of the selected visit.
    public func modelSpendChange(
        _ request: ModelSpendChange.Request, generation: Int, expectedHostID: String
    ) async throws -> ModelSpendChange {
        let incomplete = CommandError(code: .failedPrecondition, message: "Complete model prices are unavailable for this comparison.")
        func prices(_ range: Range<UInt64>) async throws -> BNUsageReport {
            try Task.checkCancellation()
            try checkTarget(generation, expectedHostID)
            let command = BNCommand.OneOf_Body.usageQuery(request.query(range))
            let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
            try Task.checkCancellation()
            try checkTarget(generation, expectedHostID)
            if case .error(let error) = reply.result {
                throw CommandError(code: error.code, message: "This Mac could not compare reported prices.")
            }
            guard case .usageReport(let raw) = reply.result, let prices = ModelSpendChange.priced(raw)
            else { throw incomplete }
            return prices
        }
        let current = try await prices(request.interval)
        guard request.matches(ModelSpend(current)) else { throw incomplete }
        let prior = try await prices(request.prior)
        guard let value = ModelSpendChange(request: request, verifiedCurrent: current, verifiedPrior: prior) else { throw incomplete }
        return value
    }

    /// Count calls for the same interval as Spend by model, not the rolling Home chart.
    public func spendToolCalls(
        interval: Range<UInt64>, offsetMinutes: Int, generation: Int, expectedHostID: String
    ) async throws -> UInt64 {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard !interval.isEmpty, let offset = Int32(exactly: offsetMinutes) else {
            throw CommandError(code: .invalidArgument, message: "Invalid spending period.")
        }
        var query = BNUsageQuery()
        query.fromMs = interval.lowerBound
        query.toMs = interval.upperBound
        query.groupBy = [.source]
        query.utcOffsetMinutes = offset
        let reply = try await enqueue(.usageQuery(query), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac could not count tool calls.")
        }
        guard case .usageReport(let report) = reply.result else { throw Self.otherKind }
        guard let calls = SpendFooter.callCount(report) else {
            throw CommandError(code: .failedPrecondition, message: "The Mac returned an incomplete tool call report.")
        }
        return calls
    }

    /// One explicitly requested, complete report on the current host connection.
    public func hourlyToolActivity(
        _ window: HourlyToolActivity.Window, generation: Int, expectedHostID: String
    ) async throws -> HourlyToolActivity.Counts {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        var query = BNUsageQuery()
        query.fromMs = window.fromMs
        query.toMs = window.toMs
        query.groupBy = [.dayHour, .source]
        query.utcOffsetMinutes = Int32(clamping: window.offsetMinutes)
        let reply = try await enqueue(.usageQuery(query), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac could not read tool activity.")
        }
        guard case .usageReport(let report) = reply.result else { throw Self.otherKind }
        guard let counts = HourlyToolActivity.Counts(report, window: window) else {
            throw CommandError(code: .failedPrecondition, message: "The Mac returned an incomplete tool activity report.")
        }
        return counts
    }

    /// Resolve one inspected Feed row before any private content is requested.
    public func recordedTurn(
        _ inspection: WorkspaceTurnReport.Inspection, generation: Int, expectedHostID: String
    ) async throws -> AgentTurnReport {
        guard inspection.hostID.utf8.elementsEqual(expectedHostID.utf8) else { throw ConnectionError.stopped }
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.usageQuery(inspection.query), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "This Mac could not inspect the selected turn.")
        }
        guard case .usageReport(let response) = reply.result, let report = inspection.verified(response) else {
            throw CommandError(code: .failedPrecondition, message: "The recorded turn changed. Refresh usage to check it again.")
        }
        return report
    }

    /// One explicitly requested, workspace-scoped set of turn totals. Never retry
    /// on a replacement host or relax the filter after a refusal.
    public func workspaceTurns(
        workspaceID: String, fromMs: UInt64, toMs: UInt64, generation: Int, expectedHostID: String
    ) async throws -> WorkspaceTurnReport {
        guard WorkspaceTurnReport.valid(workspaceID, fromMs: fromMs, toMs: toMs) else { throw Self.otherKind }
        var filter = BNUsageFilter()
        filter.key = .workspace
        filter.values = [workspaceID]
        var query = BNUsageQuery()
        query.filter = [filter]
        query.groupBy = [.workspace, .turn]
        query.fromMs = fromMs
        query.toMs = toMs
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.usageQuery(query), id: BastionID.make(), boundTo: generation)
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The host could not read usage for this workspace.")
        }
        guard case .usageReport(let report) = reply.result else { throw Self.otherKind }
        guard !report.cut else {
            throw CommandError(code: .failedPrecondition, message: "The host returned only part of this workspace’s usage.")
        }
        guard let value = WorkspaceTurnReport(report, hostID: expectedHostID, workspaceID: workspaceID, fromMs: fromMs, toMs: toMs)
        else { throw Self.otherKind }
        return value
    }

    /// A selected agent may no longer be the same target after reconnection.
    public func checkToolAccess(chatID: String, generation: Int) async throws -> ChatToolAccess {
        try Task.checkCancellation()
        guard ChatToolAccess.validID(chatID), chatActionGeneration == generation else {
            throw ConnectionError.stopped
        }
        var check = BNListChatTools()
        check.chatID = chatID
        let reply = try await enqueue(.listChatTools(check), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        guard chatActionGeneration == generation else { throw ConnectionError.stopped }
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The host could not check tool access.")
        }
        guard case .chatTools(let tools) = reply.result, let snapshot = ChatToolAccess(tools, chatID: chatID) else {
            throw Self.otherKind
        }
        return snapshot
    }

    /// Read peers once on the selected host. A reconnect needs a new request.
    public func tailnetMacs(generation: Int, expectedHostID: String) async throws -> [BNTailnetDevice] {
        let report = try await tailnetReport(generation, expectedHostID)
        guard let peers = report.selectableMacs(endpoint: dialer.endpoint) else {
            throw CommandError(code: .failedPrecondition, message: "This Mac could not verify its tailnet list.")
        }
        return peers
    }

    /// An explicit read of connected apps, without speed tests or peer probes.
    public func tailnetApps(generation: Int, expectedHostID: String) async throws -> TailnetApps {
        guard BastionID.isValid(expectedHostID) else { throw ConnectionError.stopped }
        let report = try await tailnetReport(generation, expectedHostID)
        guard let apps = TailnetApps(report, endpoint: dialer.endpoint) else {
            throw CommandError(code: .failedPrecondition, message: "This Mac could not verify its connected apps.")
        }
        return apps
    }

    private func tailnetReport(_ generation: Int, _ expectedHostID: String) async throws -> BNTailnet {
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.readTailnet(BNReadTailnet()), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "This Mac could not list devices on its tailnet.")
        }
        guard case .tailnet(let report) = reply.result else {
            throw CommandError(code: .failedPrecondition, message: "This Mac could not verify its tailnet list.")
        }
        return report
    }

    /// One explicit read on the Mac that supplied this welcome.
    public func machineFacts(generation: Int, expectedHostID: String) async throws -> MachineFacts {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.readMachineFacts(BNReadMachineFacts()), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "This Mac could not report its details.")
        }
        guard case .machineFacts(let report) = reply.result, let facts = MachineFacts(report, engine: welcomeBuild) else {
            throw Self.otherKind
        }
        return facts
    }

    /// A manual load read is for this exact paired machine and cannot follow a reconnect.
    public func machineLoad(generation: Int, expectedHostID: String) async throws -> MachineLoadSeries {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.readMachineLoad(BNReadMachineLoad()), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "This host could not report its load.")
        }
        guard case .machineLoad(let report) = reply.result, let series = MachineLoadSeries(report) else {
            throw Self.otherKind
        }
        return series
    }

    /// Settings has no workspace. Return only the safe projection for this built-in agent and default account.
    public func checkAgent(_ agent: BNAgent, generation: Int, expectedHostID: String) async throws -> DashboardAgentCheck {
        guard let kind = AgentKinds.all.first(where: { !$0.builtInID.isEmpty && $0.builtInID == agent.agentID }),
              DashboardAgentCheck.read(kind, in: [agent], statuses: [:]) == .unchecked else { throw Self.otherKind }
        var check = BNCheckAgent()
        check.agentID = agent.agentID
        check.account = AgentChoices.account(forNewChat: agent, accounts: [])
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.checkAgent(check), id: BastionID.make(), boundTo: generation)
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac could not check this agent.")
        }
        guard case .agentStatus(let status) = reply.result, status.agentID == check.agentID,
              status.account == check.account else { throw Self.otherKind }
        return .read(kind, in: [agent], statuses: [check.agentID: status])
    }

    /// One explicit home-folder check. A reconnect must never restart an agent.
    public func listAgentServers(
        _ keys: AgentInventoryKeys, generation: Int, expectedHostID: String
    ) async throws -> [BNAgentServer] {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard BastionID.isValid(expectedHostID), let request = keys.homeServerRequest else { throw Self.otherKind }
        let reply = try await enqueue(.listAgentInventory(request), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "The Mac could not read this agent’s servers.")
        }
        guard case .agentInventory(let inventory) = reply.result, let servers = keys.servers(from: inventory) else {
            throw Self.otherKind
        }
        return servers
    }

    /// Change this agent's server choice across its accounts and folders on the reviewed Mac.
    public func setAgentServer(
        _ keys: AgentInventoryKeys, server: BNAgentServer, off: Bool, generation: Int, expectedHostID: String
    ) async throws -> [BNAgentServer] {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard BastionID.isValid(expectedHostID), keys.homeServerRequest != nil,
              server.off != off, server.status != "unknown", AgentInventoryKeys.projectedServer(server) == server
        else { throw Self.otherKind }
        let inventory = try await serverSwitchReply(keys, name: server.name, off: off, generation: generation, expectedHostID: expectedHostID)
        guard let servers = keys.servers(from: inventory),
              let updated = servers.first(where: { $0.name.utf8.elementsEqual(server.name.utf8) }),
              updated.status != "unknown", updated.off == off else { throw Self.otherKind }
        return servers
    }

    public func reviewServerCopy(
        _ request: BNCheckAgentServerCopy, generation: Int, expectedHostID: String
    ) async throws -> CheckedServerCopy.Review {
        guard request.expectedRevision.isEmpty else { throw Self.otherKind }
        let (row, visit) = try await serverCopyReply(request, generation: generation, host: expectedHostID)
        guard row.serverID.isEmpty, BastionID.isValid(row.revision) else { throw Self.otherKind }
        return CheckedServerCopy.Review(request: request, revision: row.revision, hubName: row.hubName, visit: visit)
    }

    public func confirmServerCopy(
        _ review: CheckedServerCopy.Review, generation: Int, expectedHostID: String
    ) async throws -> String {
        var request = review.request
        request.expectedRevision = review.revision
        let (row, _) = try await serverCopyReply(request, generation: generation, host: expectedHostID, previous: review.visit)
        guard row.revision == review.revision, row.hubName == review.hubName,
              BastionID.isValid(row.serverID), row.serverID != row.revision else { throw Self.otherKind }
        return row.serverID
    }

    private func serverCopyReply(
        _ request: BNCheckAgentServerCopy, generation: Int, host: String, previous: UUID? = nil
    ) async throws -> (BNAgentServerCopy, UUID) {
        try Task.checkCancellation()
        try checkTarget(generation, host)
        if let previous, previous != serverCopy?.visit { throw ConnectionError.stopped }
        guard BastionID.isValid(host), serverCopy?.accepts(request) == true else {
            throw CommandError(code: .failedPrecondition, message: "Read this agent’s servers again on the current Mac.")
        }
        // Retire the old review before suspending, including on a lost receipt.
        let visit = UUID()
        serverCopy?.visit = visit
        let reply = try await enqueue(.checkAgentServerCopy(request), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, host)
        guard serverCopy?.visit == visit else { throw ConnectionError.stopped }
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "The Mac could not verify the copy. Check the hub before trying again.")
        }
        guard case .agentServerCopy(let row) = reply.result, row.unknownFields.data.isEmpty, row.hasTarget,
              CheckedServerCopy.matches(row.target, request), row.hubName == AgentInventoryReply.copyName(request.name)
        else { throw Self.otherKind }
        return (row, visit)
    }

    /// The Mac needs all sections of the selected account's home or workspace inventory.
    public func switchAgentServer(
        _ keys: AgentInventoryKeys, name: String, off: Bool, generation: Int, expectedHostID: String?
    ) async throws -> BNAgentInventory {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard keys.canSwitch(name) else { throw Self.otherKind }
        let inventory = try await serverSwitchReply(keys, name: name, off: off, generation: generation, expectedHostID: expectedHostID)
        guard keys.containsServer(name, off: off, in: inventory) else { throw Self.otherKind }
        return inventory
    }

    private func serverSwitchReply(
        _ keys: AgentInventoryKeys, name: String, off: Bool, generation: Int, expectedHostID: String?
    ) async throws -> BNAgentInventory {
        var command = BNAgentInventoryAction()
        command.agent = keys.agent
        command.account = keys.account
        command.organizationID = keys.organizationID
        command.workspaceID = keys.workspaceID
        command.action = off ? .serverOff(name) : .serverOn(name)
        let reply = try await enqueue(.agentInventoryAction(command), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "Couldn’t confirm the server change. Read the agent’s servers again.")
        }
        guard case .agentInventory(let inventory) = reply.result else { throw Self.otherKind }
        return inventory
    }

    public func mcpHeaderKeys(
        _ request: BNMcpHeaderKeys, generation: Int, expectedHostID: String
    ) async throws -> BNMcpHeaderList {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard !expectedHostID.isEmpty, request.validAction else {
            throw CommandError(code: .invalidArgument, message: "Check this server and the header keys.")
        }
        let reply = try await enqueue(.mcpHeaderKeys(request), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "Couldn’t confirm the header keys. Reopen this server and check its settings.")
        }
        guard case .mcpHeaderList(let list) = reply.result, request.accepts(list) else { throw Self.otherKind }
        return list
    }

    public func habitActivity(
        _ revision: String, generation: Int, expectedHostID: String?
    ) async throws -> BNHabitActivity {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard revision.isEmpty || BastionID.isValid(revision) else { throw Self.otherKind }
        let request = BNReadHabitActivity.with { $0.expectedRevision = revision }
        let reply = try await enqueue(.readHabitActivity(request), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "Refresh Habits and check activity again.")
        }
        guard case .habitActivity(let chart) = reply.result, chart.unknownFields.data.isEmpty,
              chart.revision.utf8.elementsEqual(revision.utf8), chart.checkedMs >= Limits.habitPastMs,
              chart.checkedMs <= UInt64(Int64.max) - Limits.habitFutureMs,
              chart.calls.count == Int(Limits.habitPastMs / Limits.habitBucketMs),
              chart.calls.allSatisfy({ $0 <= UInt64(Int64.max) }) else { throw Self.otherKind }
        return chart
    }

    public func habits(generation: Int, expectedHostID: String?) async throws -> BNHabitBook {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.listHabits(.init()), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "This Mac couldn’t read Habits. Check that Bastion is up to date.")
        }
        guard case .habitBook(let book) = reply.result, try HabitBook.valid(book) else { throw Self.otherKind }
        return book
    }

    public func changeHabit(_ change: BNChangeHabit, generation: Int, expectedHostID: String?) async throws {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard HabitBook.valid(change) else {
            throw CommandError(code: .invalidArgument, message: "Check your habit and refresh the list before trying again.")
        }
        let reply = try await enqueue(.changeHabit(change), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "This Mac couldn’t update Habits. Refresh before trying again.")
        }
        guard case .done(let receipt) = reply.result, receipt.unknownFields.data.isEmpty else { throw Self.otherKind }
    }

    public func ownerMemories(generation: Int, expectedHostID: String?) async throws -> BNOwnerMemories {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.listOwnerMemories(.init()), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            throw CommandError(code: error.code, message: "This Mac could not read Memory. Check that Bastion is up to date.")
        }
        guard case .ownerMemories(let book) = reply.result, try OwnerMemoryBook.valid(book) else { throw Self.otherKind }
        return book
    }

    /// The receipt carries no note text. A new read supplies the saved words and revision.
    public func changeOwnerMemory(_ change: BNChangeOwnerMemory, generation: Int, expectedHostID: String?) async throws {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard change.unknownFields.data.isEmpty, change.remember.unknownFields.data.isEmpty,
              change.revise.unknownFields.data.isEmpty else {
            throw CommandError(code: .invalidArgument, message: "Refresh Memory before changing it.")
        }
        let reply = try await enqueue(.changeOwnerMemory(change), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result, error.unknownFields.data.isEmpty {
            let message: String
            switch error.code {
            case .limitExceeded: message = "Memory is full on this Mac."
            case .failedPrecondition, .notFound, .alreadyExists: message = "Memory may have changed. Reload and review your edit."
            default: message = "The Mac did not save this change. Check Memory before trying again."
            }
            throw CommandError(code: error.code, message: message)
        }
        guard case .done(let receipt) = reply.result, receipt.unknownFields.data.isEmpty else { throw Self.otherKind }
    }

    /// Reads only this phone's choices, from the Mac named by its current pairing.
    public func phoneAlerts(generation: Int, expectedHostID: String) async throws -> BNPhoneAlerts {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.readPhoneAlerts(.init()), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "This Mac couldn’t read the alert settings. Check the pairing and Mac version.")
        }
        guard case .phoneAlerts(let alerts) = reply.result, alerts.unknownFields.data.isEmpty,
              BastionID.isValid(alerts.revision) || alerts == BNPhoneAlerts() else { throw Self.otherKind }
        return alerts
    }

    /// The receipt carries no switch values. Read them back on the same connection.
    public func changePhoneAlerts(_ change: BNChangePhoneAlerts, generation: Int, expectedHostID: String) async throws {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard change.unknownFields.data.isEmpty, change.expectedRevision.isEmpty || BastionID.isValid(change.expectedRevision),
              change.hasMuteNeedsYou, change.hasMuteFinished, change.hasMuteFailed else {
            throw CommandError(code: .invalidArgument, message: "Refresh these alerts before changing them.")
        }
        let reply = try await enqueue(.changePhoneAlerts(change), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "Check the current alert settings on this Mac before trying again.")
        }
        guard case .done = reply.result else { throw Self.otherKind }
    }

    /// Neither review alert is enabled until this pairing opts in.
    public func reviewAlerts(generation: Int, expectedHostID: String) async throws -> BNReviewAlerts {
        let reply = try await reviewAlertReply(nil, generation: generation, host: expectedHostID)
        guard case .reviewAlerts(let alerts) = reply.result, alerts.unknownFields.data.isEmpty,
              BastionID.isValid(alerts.revision) || alerts == BNReviewAlerts() else { throw Self.otherKind }
        return alerts
    }

    /// A receipt confirms dispatch. Only a fresh read on this generation can confirm the saved choices.
    public func changeReviewAlerts(_ change: BNChangeReviewAlerts, generation: Int, expectedHostID: String) async throws {
        let reply = try await reviewAlertReply(change, generation: generation, host: expectedHostID)
        guard case .done(let receipt) = reply.result, receipt.unknownFields.data.isEmpty else { throw Self.otherKind }
    }

    private func reviewAlertReply(_ change: BNChangeReviewAlerts?, generation: Int, host: String) async throws -> BNCommandResult {
        try Task.checkCancellation()
        try checkTarget(generation, host)
        let command: BNCommand.OneOf_Body
        if let change {
            guard change.hasReadyToMerge, change.hasMerged, change.unknownFields.data.isEmpty,
                  change.expectedRevision.isEmpty || BastionID.isValid(change.expectedRevision) else {
                throw CommandError(code: .invalidArgument, message: "Refresh the pull request alerts before changing them.")
            }
            command = .changeReviewAlerts(change)
        } else {
            command = .readReviewAlerts(.init())
        }
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, host)
        guard reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result {
            guard error.unknownFields.data.isEmpty else { throw Self.otherKind }
            if case .UNRECOGNIZED = error.code { throw Self.otherKind }
            throw CommandError(code: error.code, message: "Check the pull request alerts on this Mac before trying again.")
        }
        return reply
    }

    /// Only for an item displayed on a legacy host. Never used to retry a checked answer.
    public func answerChiefItem(
        _ request: BNAnswerChiefItem, generation: Int, expectedHostID: String
    ) async throws -> BNChiefItem {
        try await chiefAnswerReply(.answerChiefItem(request), generation, expectedHostID)
    }

    public func answerCurrentChiefItem(
        _ request: BNAnswerCurrentChiefItem, generation: Int, expectedHostID: String
    ) async throws -> BNChiefItem {
        guard BastionID.isValid(expectedHostID) else { throw ConnectionError.stopped }
        guard CheckedChiefAnswer.valid(request) else {
            throw CommandError(code: .invalidArgument, message: "Review this item again before answering.")
        }
        let item = try await chiefAnswerReply(.answerCurrentChiefItem(request), generation, expectedHostID)
        guard CheckedChiefAnswer.accepts(item, for: request) else { throw Self.otherKind }
        return item
    }

    private func chiefAnswerReply(
        _ command: BNCommand.OneOf_Body, _ generation: Int, _ host: String
    ) async throws -> BNChiefItem {
        try Task.checkCancellation()
        try checkTarget(generation, host)
        let id = BastionID.make()
        let reply = try await enqueue(command, id: id, boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, host)
        guard reply.commandID == id, reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result {
            guard error.unknownFields.data.isEmpty, error.code != .unspecified else { throw Self.otherKind }
            if case .UNRECOGNIZED = error.code { throw Self.otherKind }
            throw CommandError(code: error.code, message: "This Mac could not confirm the answer to Chief.")
        }
        guard case .chiefItem(let item) = reply.result else { throw Self.otherKind }
        return item
    }

    /// A failed test can start an agent. Never retry it on another connection or as an unchecked answer.
    public func answerCurrentTest(_ request: BNAnswerCurrentTest, generation: Int, expectedHostID: String) async throws {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        let answer = request.answer
        let item = request.expectedItem
        guard request.hasAnswer, request.hasExpectedItem, request.unknownFields.data.isEmpty,
              item.unknownFields.data.isEmpty, answer.unknownFields.data.isEmpty,
              !answer.workspaceID.isEmpty, !request.projectID.isEmpty,
              !answer.workspaceID.contains(where: \.isWhitespace), !request.projectID.contains(where: \.isWhitespace),
              !request.branch.isEmpty, request.workspaceCreatedMs > 0, request.progressUpdatedMs > 0,
              !item.id.isEmpty, item.id.utf8.elementsEqual(answer.itemID.utf8),
              item.answer == .open, item.note.isEmpty, item.answeredMs == 0, item.laterUntilMs == 0,
              answer.answer == .doesNotWork || ((answer.answer == .works || answer.answer == .later) && answer.note.isEmpty)
        else { throw CommandError(code: .invalidArgument, message: "Review this test again before answering.") }
        let reply = try await enqueue(.answerCurrentTest(request), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "Check the latest test on this Mac before trying again.")
        }
        guard case .done = reply.result else { throw Self.otherKind }
    }

    /// Done only acknowledges the command. Wait for matching open progress before reporting success.
    public func reopenCurrentTest(_ test: ReopenTest, generation: Int, expectedHostID: String) async throws {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard BastionID.isValid(expectedHostID) else { throw ConnectionError.stopped }
        let message = "Check the latest test on this Mac before reopening it."
        guard test.claim() else { throw CommandError(code: .failedPrecondition, message: message) }
        let id = BastionID.make()
        let reply = try await enqueue(.reopenCurrentTest(test.request), id: id, boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.commandID == id, reply.unknownFields.data.isEmpty else { throw Self.otherKind }
        if case .error(let error) = reply.result {
            guard error.unknownFields.data.isEmpty, error.code != .unspecified else { throw Self.otherKind }
            if case .UNRECOGNIZED = error.code { throw Self.otherKind }
            throw CommandError(code: error.code, message: message)
        }
        guard case .done(let done) = reply.result, done.unknownFields.data.isEmpty else { throw Self.otherKind }
    }

    /// Voice choices belong to one host. Never replay a selection after a reconnect.
    public func runVoiceSettings(
        _ command: BNCommand.OneOf_Body, generation: Int, expectedHostID: String
    ) async throws -> BNCommandResult {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        switch command {
        case .readVoiceSettings, .listVoices, .setVoiceSettings, .readVoiceAgent, .setVoiceAgent: break
        default: throw CommandError(code: .invalidArgument, message: "This command is not a voice setting.")
        }
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        return reply
    }

    /// CONTRACTS-6 correction 34. Missing GitHub access also returns failedPrecondition.
    public static let shipOriginMoved = CommandError(
        code: .failedPrecondition, message: "origin has commits that this branch does not have")

    static func shipRefusal(_ error: BNError, for command: BNCommand.OneOf_Body) -> CommandError {
        if case .pushBranch(let push) = command, !push.force, error.code == shipOriginMoved.code,
           error.message.utf8.elementsEqual(shipOriginMoved.message.utf8) { return shipOriginMoved }
        return CommandError(code: error.code, message: "Check the branch on GitHub before trying again.")
    }

    /// A push or creation reviewed on this connection must never be resent on another one.
    public func runShipWrite(_ command: BNCommand.OneOf_Body, generation: Int, expectedHostID: String) async throws {
        try Task.checkCancellation()
        guard connectionVersion == Limits.protocolVersion else { throw ConnectionError.stopped }
        try checkTarget(generation, expectedHostID)
        switch command {
        case .pushBranch, .createPullRequest: break
        default: throw CommandError(code: .invalidArgument, message: "Choose Push or Create in Ship.")
        }
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        switch reply.result {
        case .pullRequest, .done: return
        case .error(let error):
            throw Self.shipRefusal(error, for: command)
        default: throw Self.otherKind
        }
    }

    /// Review one open request. The caller also matches this target against the visible project and login.
    public func preparePullMerge(
        _ request: BNPreparePullMerge, generation: Int, expectedHostID: String
    ) async throws -> BNPullMergeTarget {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard request.unknownFields.data.isEmpty, BastionID.isValid(request.workspaceID),
              BranchHistory.validTime(request.workspaceCreatedMs), request.number > 0 else {
            throw CommandError(code: .invalidArgument, message: "Review the current pull request first.")
        }
        let reply = try await enqueue(.preparePullMerge(request), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "This Mac couldn’t verify the pull request. Check its status and host version.")
        }
        guard case .pullMergeTarget(let target) = reply.result, Self.validMergeTarget(target),
              target.workspaceID == request.workspaceID, target.workspaceCreatedMs == request.workspaceCreatedMs,
              target.number == request.number else { throw Self.otherKind }
        return target
    }

    private static func validMergeTarget(_ target: BNPullMergeTarget) -> Bool {
        target.unknownFields.data.isEmpty && target.number > 0
            && BastionID.isValid(target.workspaceID) && BranchHistory.validTime(target.workspaceCreatedMs)
            && BastionID.isValid(target.projectID) && BranchHistory.validTime(target.projectCreatedMs)
            && BastionID.isValid(target.organizationID) && BastionID.isValid(target.gitLoginID)
            && GitHubOrigin.repository("https://github.com/" + target.repo) == target.repo
            && BranchHistory.Request.validRef(target.branch) && BranchHistory.Request.validRef(target.base)
            && target.branch != target.base && BranchHistory.objectID(target.head)
    }

    /// Submit only the exact target shown to the owner, on the connection that prepared it.
    public func confirmPullMerge(
        _ target: BNPullMergeTarget, method: BNMergeMethod, generation: Int, expectedHostID: String
    ) async throws -> BNPullRequest {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard Self.validMergeTarget(target), method == .merge || method == .squash || method == .rebase else {
            throw CommandError(code: .invalidArgument, message: "Review the commit and merge method again.")
        }
        let command = BNConfirmPullMerge.with { $0.target = target; $0.method = method }
        let reply = try await enqueue(.confirmPullMerge(command), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The merge couldn’t be confirmed. Check GitHub before trying again.")
        }
        guard case .pullRequest(let pull) = reply.result, pull.number == target.number,
              pull.state == .merged || pull.state == .open || pull.state == .closed,
              pull.url == "https://github.com/\(target.repo)/pull/\(target.number)" else { throw Self.otherKind }
        return pull
    }

    private func checkLiveTarget(_ generation: Int, _ expectedHostID: String?) throws {
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        if let expectedHostID {
            guard !expectedHostID.isEmpty, !expectedHostID.contains(where: \.isWhitespace),
                  expectedHostID.utf8.elementsEqual(welcomeHostID.utf8) else { throw ConnectionError.stopped }
        }
    }

    private func checkTarget(_ generation: Int, _ expectedHostID: String?) throws {
        try checkLiveTarget(generation, expectedHostID)
        guard connectionVersion == Limits.protocolVersion else {
            throw CommandError(code: .failedPrecondition, message: "This command needs protocol 2.")
        }
    }

    // The drawer and ordinary Changes support protocol 1. Neither can carry
    // a selection from one connection to its replacement.
    private func liveReply(
        _ command: BNCommand.OneOf_Body, generation: Int, host: String?,
        failure: String = "The Mac could not confirm the chat’s tools."
    ) async throws -> BNCommandResult.OneOf_Result {
        try Task.checkCancellation()
        try checkLiveTarget(generation, host)
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkLiveTarget(generation, host)
        guard reply.unknownFields.data.isEmpty, let result = reply.result else { throw Self.otherKind }
        if case .error(let error) = result {
            throw CommandError(code: error.code, message: failure)
        }
        return result
    }

    /// Read the drawer of this chat on the connection that displayed it.
    public func listChatTools(_ chatID: String, generation: Int, expectedHostID: String?) async throws -> BNChatTools {
        guard ChatToolAccess.validID(chatID) else { throw Self.otherKind }
        let request = BNListChatTools.with { $0.chatID = chatID }
        let reply = try await liveReply(.listChatTools(request), generation: generation, host: expectedHostID)
        guard case .chatTools(let list) = reply, list.unknownFields.data.isEmpty,
              list.chatID.utf8.elementsEqual(chatID.utf8) else { throw Self.otherKind }
        return list
    }

    /// Apply the selected drawer row to this workspace only.
    public func setToolState(
        organizationID: String, workspaceID: String, key: String, state: BNToolState,
        generation: Int, expectedHostID: String?
    ) async throws {
        guard ChatToolAccess.validID(organizationID), ChatToolAccess.validID(workspaceID),
              ChatToolAccess.validID(key), [.on, .off, .always, .inherit].contains(state)
        else { throw Self.otherKind }
        let request = BNSetToolState.with {
            $0.organizationID = organizationID
            $0.workspaceID = workspaceID
            $0.key = key
            $0.state = state
        }
        let reply = try await liveReply(.setToolState(request), generation: generation, host: expectedHostID)
        guard case .done(let done) = reply, done.unknownFields.data.isEmpty else { throw Self.otherKind }
    }

    /// Only an explicit selection on this connection can authorize the viewer's read.
    public func workspaceArtifact(
        _ workspace: BNWorkspace, path: String, generation: Int, expectedHostID: String
    ) async throws -> WorkspaceArtifact {
        try checkArtifactWorkspace(workspace)
        guard WorkspaceArtifact.accepts(path: path) else {
            throw CommandError(code: .failedPrecondition, message: "Choose a page in a ready workspace.")
        }
        var request = BNReadWorkspaceArtifact()
        request.workspaceID = workspace.workspaceID
        request.workspaceCreatedMs = workspace.createdMs
        request.path = path
        let reply = try await reviewRead(
            .readWorkspaceArtifact(request), generation: generation, hostID: expectedHostID,
            failure: "The Mac could not read this page."
        )
        guard case .file(let file) = reply else { throw Self.otherKind }
        let artifact = try WorkspaceArtifact(file, expectedPath: path)
        try Task.checkCancellation()
        return artifact
    }

    /// Names only. A selection still needs a fresh verified read of this workspace.
    public func workspaceArtifacts(
        _ workspace: BNWorkspace, generation: Int, expectedHostID: String
    ) async throws -> WorkspaceArtifact.Listing {
        try checkArtifactWorkspace(workspace)
        var scan = WorkspaceArtifact.Scan()
        var request = BNListFiles()
        request.workspaceID = workspace.workspaceID
        while true {
            request.after = scan.after
            let reply = try await reviewRead(
                .listFiles(request), generation: generation, hostID: expectedHostID,
                failure: "The Mac could not list the workspace pages."
            )
            guard case .files(let files) = reply else { throw Self.otherKind }
            if let list = try scan.append(files) {
                try Task.checkCancellation()
                return list
            }
        }
    }

    public func archivedArtifacts(
        _ workspace: BNWorkspace, generation: Int, expectedHostID: String
    ) async throws -> ArchivedArtifactList {
        try Task.checkCancellation()
        guard let target = ArchivedArtifactList.target(workspace) else { throw ArchivedArtifactList.changed }
        let reply = try await reviewRead(
            .listArchivedArtifacts(target), generation: generation, hostID: expectedHostID,
            failure: "The Mac could not list pages in this archive."
        )
        guard case .archivedArtifacts(let list) = reply else { throw Self.otherKind }
        let verified = try ArchivedArtifactList(list, workspace: workspace, connection: self, generation: generation, host: expectedHostID)
        try Task.checkCancellation()
        return verified
    }

    public func archivedArtifact(
        _ path: String, workspace: BNWorkspace, in list: ArchivedArtifactList
    ) async throws -> WorkspaceArtifact {
        try Task.checkCancellation()
        guard list.connection === self else { throw ConnectionError.stopped }
        try list.check(path, in: workspace)
        var read = BNReadArchivedArtifact()
        read.source.workspaceID = workspace.workspaceID
        read.source.workspaceCreatedMs = workspace.createdMs
        read.source.path = path
        read.archivedMs = workspace.archivedMs
        let reply = try await reviewRead(
            .readArchivedArtifact(read), generation: list.generation, hostID: list.host,
            failure: "The Mac could not read this archived page."
        )
        guard case .file(let file) = reply else { throw Self.otherKind }
        let page = try WorkspaceArtifact(file, expectedPath: path, origin: .archived(list.visit))
        try Task.checkCancellation()
        return page
    }

    public func savedArtifacts(generation: Int, expectedHostID: String) async throws -> SavedArtifactList {
        let reply = try await reviewRead(
            .listSavedArtifacts(BNListSavedArtifacts()), generation: generation, hostID: expectedHostID,
            failure: "The Mac could not list saved pages."
        )
        guard case .savedArtifacts(let list) = reply else { throw Self.otherKind }
        return try SavedArtifactList(list, connection: self, generation: generation, host: expectedHostID)
    }

    public func savedArtifact(
        _ entry: SavedArtifactList.Entry, workspace: BNWorkspace, in list: SavedArtifactList
    ) async throws -> WorkspaceArtifact {
        guard list.connection === self else { throw ConnectionError.stopped }
        try list.check(entry, in: workspace)
        var read = BNReadSavedArtifact()
        read.saved = entry.wire
        let reply = try await reviewRead(
            .readSavedArtifact(read), generation: list.generation, hostID: list.host,
            failure: "The Mac could not open this saved page. Refresh and choose again."
        )
        guard case .file(let file) = reply else { throw Self.otherKind }
        guard file.revision == entry.revision, file.bytes == entry.wire.bytes else { throw SavedArtifactList.changed }
        let page = try WorkspaceArtifact(file, expectedPath: entry.path, origin: .saved)
        try Task.checkCancellation()
        return page
    }

    public func saveArtifact(
        _ page: WorkspaceArtifact, workspace: BNWorkspace, in list: SavedArtifactList
    ) async throws -> SavedArtifactList {
        try checkArtifactWorkspace(workspace)
        guard page.origin == .workspace else { throw SavedArtifactList.changed }
        return try await savePage(page, workspace: workspace, in: list)
    }

    public func saveArchivedArtifact(
        _ page: WorkspaceArtifact, workspace: BNWorkspace, archive: ArchivedArtifactList, in list: SavedArtifactList
    ) async throws -> SavedArtifactList {
        try Task.checkCancellation()
        guard archive.connection === self, list.connection === self, list.generation == archive.generation,
              list.host.utf8.elementsEqual(archive.host.utf8) else { throw ConnectionError.stopped }
        try archive.check(page.path, in: workspace)
        guard page.origin == .archived(archive.visit) else { throw ArchivedArtifactList.changed }
        return try await savePage(page, workspace: workspace, in: list, archivedMs: workspace.archivedMs)
    }

    private func savePage(
        _ page: WorkspaceArtifact, workspace: BNWorkspace, in list: SavedArtifactList, archivedMs: UInt64? = nil
    ) async throws -> SavedArtifactList {
        guard list.entry(for: workspace, path: page.path) == nil else { throw SavedArtifactList.changed }
        var save = BNSaveArtifact()
        save.source.workspaceID = workspace.workspaceID
        save.source.workspaceCreatedMs = workspace.createdMs
        save.source.path = page.path
        save.revision = page.revision
        let command: BNCommand.OneOf_Body
        if let archivedMs {
            var change = BNSaveArchivedArtifact()
            change.page = save
            change.archivedMs = archivedMs
            change.expectedRevision = list.revision
            command = .saveArchivedArtifact(change)
        } else {
            var change = BNChangeSavedArtifact()
            change.save = save
            change.expectedRevision = list.revision
            command = .changeSavedArtifact(change)
        }
        let updated = try await changeSavedArtifacts(command, in: list)
        guard let entry = updated.entry(for: workspace, path: page.path),
              entry.revision == page.revision, entry.wire.bytes == UInt64(page.html.utf8.count) else {
            throw SavedArtifactList.changed
        }
        try updated.checkChange(from: list, adding: entry)
        try Task.checkCancellation()
        return updated
    }

    public func removeSavedArtifact(
        _ entry: SavedArtifactList.Entry, workspace: BNWorkspace, in list: SavedArtifactList
    ) async throws -> SavedArtifactList {
        try list.check(entry, in: workspace)
        var change = BNChangeSavedArtifact()
        change.expectedRevision = list.revision
        change.remove = entry.wire
        let updated = try await changeSavedArtifacts(.changeSavedArtifact(change), in: list)
        try updated.checkChange(from: list, removing: entry)
        return updated
    }

    private func changeSavedArtifacts(
        _ command: BNCommand.OneOf_Body, in list: SavedArtifactList
    ) async throws -> SavedArtifactList {
        guard list.connection === self else { throw ConnectionError.stopped }
        let reply = try await reviewRead(
            command, generation: list.generation, hostID: list.host,
            failure: "The Mac did not confirm this change. Check saved pages again."
        )
        guard case .savedArtifacts(let updated) = reply else { throw Self.otherKind }
        return try SavedArtifactList(updated, connection: self, generation: list.generation, host: list.host)
    }

    private func checkArtifactWorkspace(_ workspace: BNWorkspace) throws {
        try Task.checkCancellation()
        guard workspace.state == .ready, BastionID.isValid(workspace.workspaceID), workspace.createdMs != 0,
              workspace.archivedMs == 0, workspace.movedMs == 0, workspace.moveID.isEmpty,
              workspace.movedToHostID.isEmpty else {
            throw CommandError(code: .failedPrecondition, message: "Choose a ready workspace.")
        }
    }

    /// An ordinary Changes list can be partial. It cannot authorize a tool step.
    public func readChanges(
        workspaceID: String, path: String? = nil, oldPath: String = "", generation: Int, expectedHostID: String
    ) async throws -> BNCommandResult.OneOf_Result {
        guard !workspaceID.isEmpty, !workspaceID.contains(where: \.isWhitespace) else { throw Self.otherKind }
        let command: BNCommand.OneOf_Body
        if let path {
            guard BNWorkspaceDiff.validStepPath(path),
                  oldPath.isEmpty || (BNWorkspaceDiff.validStepPath(oldPath) && !path.utf8.elementsEqual(oldPath.utf8))
            else { throw Self.otherKind }
            command = .diffFile(.with { $0.workspaceID = workspaceID; $0.path = path; $0.oldPath = oldPath })
        } else {
            guard oldPath.isEmpty else { throw Self.otherKind }
            command = .diffWorkspace(.with { $0.workspaceID = workspaceID })
        }
        let result = try await liveReply(command, generation: generation, host: expectedHostID,
                                         failure: "The Mac could not read these changes.")
        switch (path, result) {
        case (nil, .diff(let list)):
            guard list.files.count <= Limits.diffFilesMax, list.skipped.count <= Limits.checkpointSkippedMax
            else { throw Self.otherKind }
        case (.some(let path), .fileDiff(let file)):
            guard file.path.utf8.elementsEqual(path.utf8), file.text.utf8.count <= Limits.diffFileMaxBytes
            else { throw Self.otherKind }
        default: throw Self.otherKind
        }
        return result
    }

    /// A step in a chat addresses one visible Mac. Generic review reads can be
    /// retried, but the selected step cannot authorize a different connection.
    public func diffWorkspace(workspaceID: String, generation: Int, expectedHostID: String) async throws -> BNWorkspaceDiff {
        guard BastionID.isValid(workspaceID) else { throw Self.otherKind }
        var request = BNDiffWorkspace()
        request.workspaceID = workspaceID
        let result = try await reviewRead(.diffWorkspace(request), generation: generation, hostID: expectedHostID)
        guard case .diff(let diff) = result else { throw Self.otherKind }
        try diff.checkForStep()
        return diff
    }

    /// The caller checks the selected entry against the current list, including any old path.
    public func diffFile(
        workspaceID: String, path: String, oldPath: String = "", generation: Int, expectedHostID: String
    ) async throws -> BNFileDiff {
        guard BastionID.isValid(workspaceID), BNWorkspaceDiff.validStepPath(path),
              oldPath.isEmpty || (BNWorkspaceDiff.validStepPath(oldPath) && path != oldPath)
        else { throw Self.otherKind }
        var request = BNDiffFile()
        request.workspaceID = workspaceID
        request.path = path
        request.oldPath = oldPath
        let result = try await reviewRead(.diffFile(request), generation: generation, hostID: expectedHostID)
        guard case .fileDiff(let diff) = result, diff.path.utf8.elementsEqual(path.utf8),
              diff.text.utf8.count <= Limits.diffFileMaxBytes else { throw Self.otherKind }
        return diff
    }

    private func reviewRead(
        _ command: BNCommand.OneOf_Body, generation: Int, hostID: String,
        failure: String = "The Mac could not read these changes."
    ) async throws -> BNCommandResult.OneOf_Result {
        try Task.checkCancellation()
        try checkTarget(generation, hostID)
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, hostID)
        guard let result = reply.result else { throw Self.otherKind }
        if case .error(let error) = result {
            throw CommandError(code: error.code, message: failure)
        }
        return result
    }

    /// An existing process can still be stopping. Its reply may precede the
    /// account change, so the caller must also see the matching host event.
    public func updateChat(_ expected: BNChat, account: String, generation: Int, expectedHostID: String) async throws -> BNChat {
        guard OrganizationAccounts.display(account) == account, account != expected.account else {
            throw CommandError(code: .invalidArgument, message: "Choose another verified account for this chat.")
        }
        var update = BNUpdateChat()
        update.chatID = expected.chatID
        update.account = account
        let reply = try await waitingChat(.updateChat(update), expected: expected,
                                          generation: generation, host: expectedHostID)
        guard case .chat(let chat) = reply.result else { throw Self.otherKind }
        if chat == expected, chat.account.utf8.elementsEqual(expected.account.utf8) { return chat }
        guard chat.chatID == expected.chatID, chat.workspaceID == expected.workspaceID,
              chat.createdMs == expected.createdMs, chat.parentChatID.isEmpty,
              chat.agent.utf8.elementsEqual(expected.agent.utf8), chat.state == .limitWait,
              chat.lastSeq > expected.lastSeq, chat.account.utf8.elementsEqual(account.utf8) else {
            throw CommandError(code: .internal, message: "The Mac did not confirm the requested chat and account.")
        }
        return chat
    }

    /// Only after a fresh check of the updated chat on the host stream.
    public func retryChat(_ expected: BNChat, generation: Int, expectedHostID: String) async throws {
        guard expected.resetsAtMs == 0 else {
            throw CommandError(code: .failedPrecondition, message: "This chat is still waiting for a reset.")
        }
        var retry = BNRetryChat()
        retry.chatID = expected.chatID
        let reply = try await waitingChat(.retryChat(retry), expected: expected,
                                          generation: generation, host: expectedHostID)
        guard case .done = reply.result else { throw Self.otherKind }
    }

    private func waitingChat(_ command: BNCommand.OneOf_Body, expected: BNChat, generation: Int,
                             host: String) async throws -> BNCommandResult {
        try Task.checkCancellation()
        try checkTarget(generation, host)
        guard BastionID.isValid(expected.chatID), BastionID.isValid(expected.workspaceID),
              expected.parentChatID.isEmpty, expected.state == .limitWait, expected.lastSeq > 0,
              expected.pendingApprovals == 0, !expected.hasRetry, expected.continuesAtMs == 0,
              OrganizationAccounts.display(expected.account) == expected.account else {
            throw CommandError(code: .invalidArgument, message: "Check the latest waiting chat on this Mac.")
        }
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, host)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac declined the change. Check the waiting chat.")
        }
        return reply
    }

    /// Discovery only reads the workspace's env files. Redis is contacted
    /// separately, on an explicit scan or key selection.
    public func listRedisSources(_ request: BNListRedisSources, generation: Int, expectedHostID: String) async throws -> BNRedisSources {
        let reply = try await redisRead(.listRedisSources(request), generation, expectedHostID)
        guard case .redisSources(let list) = reply, try list.confirms(request) else { throw Self.otherKind }
        try Task.checkCancellation()
        return list
    }

    public func scanRedis(_ request: BNScanRedis, generation: Int, expectedHostID: String) async throws -> BNRedisBatch {
        let reply = try await redisRead(.scanRedis(request), generation, expectedHostID)
        guard case .redisBatch(let batch) = reply, try batch.confirms(request) else { throw Self.otherKind }
        try Task.checkCancellation()
        return batch
    }

    public func readRedisKey(_ request: BNReadRedisKey, generation: Int, expectedHostID: String) async throws -> BNRedisKey {
        let reply = try await redisRead(.readRedisKey(request), generation, expectedHostID)
        guard case .redisKey(let key) = reply, try key.confirms(request) else { throw Self.otherKind }
        try Task.checkCancellation()
        return key
    }

    public func readRedisEntries(_ request: BNReadRedisEntries, generation: Int, expectedHostID: String) async throws -> BNRedisEntries {
        let reply = try await redisRead(.readRedisEntries(request), generation, expectedHostID)
        guard case .redisEntries(let page) = reply, try page.confirms(request) else { throw Self.otherKind }
        try Task.checkCancellation()
        return page
    }

    public func readRedisStream(_ request: BNReadRedisStream, generation: Int, expectedHostID: String) async throws -> BNRedisStreamPage {
        let reply = try await redisRead(.readRedisStream(request), generation, expectedHostID)
        guard case .redisStreamPage(let page) = reply, try page.confirms(request) else { throw Self.otherKind }
        try Task.checkCancellation()
        return page
    }

    public func readRedisServer(_ target: BNRedisTarget, generation: Int, expectedHostID: String) async throws -> BNRedisServerFacts {
        let reply = try await redisRead(.readRedisServer(target), generation, expectedHostID)
        guard case .redisServerFacts(let facts) = reply, try facts.confirms(target) else { throw Self.otherKind }
        try Task.checkCancellation()
        return facts
    }

    public func readRedisSlowLog(_ target: BNRedisTarget, generation: Int, expectedHostID: String) async throws -> BNRedisSlowLog {
        let reply = try await redisRead(.readRedisSlowLog(target), generation, expectedHostID)
        guard case .redisSlowLog(let log) = reply, try log.confirms(target) else { throw Self.otherKind }
        try Task.checkCancellation()
        return log
    }

    public func readRedisMetadata(_ request: BNReadRedisMetadata, generation: Int, expectedHostID: String) async throws -> BNRedisMetadata {
        let reply = try await redisRead(.readRedisMetadata(request), generation, expectedHostID)
        guard case .redisMetadata(let batch) = reply, try batch.confirms(request) else { throw Self.otherKind }
        try Task.checkCancellation()
        return batch
    }

    private func redisRead(_ command: BNCommand.OneOf_Body, _ generation: Int, _ hostID: String) async throws -> BNCommandResult.OneOf_Result {
        try Task.checkCancellation()
        guard BastionID.isValid(hostID) else { throw ConnectionError.stopped }
        try checkTarget(generation, hostID)
        let valid = switch command {
        case .listRedisSources(let request): request.validRedisRequest
        case .scanRedis(let request): request.validRedisRequest
        case .readRedisKey(let request): request.validRedisRequest
        case .readRedisEntries(let request): request.validRedisRequest
        case .readRedisStream(let request): request.validRedisRequest
        case .readRedisServer(let target), .readRedisSlowLog(let target): target.validRedisRequest
        case .readRedisMetadata(let request): try request.validRedisRequest
        default: false
        }
        guard valid else { throw CommandError(code: .invalidArgument, message: "Check the Redis selection and filters.") }
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, hostID)
        guard reply.unknownFields.data.isEmpty, let result = reply.result else { throw Self.otherKind }
        if case .error(let error) = result {
            guard error.unknownFields.data.isEmpty else { throw Self.otherKind }
            if case .UNRECOGNIZED = error.code { throw Self.otherKind }
            throw CommandError(code: error.code, message: "The Mac could not complete this Redis read. Check the connection.")
        }
        return result
    }

    /// Build it may be sent again with the same ask ID only after a fresh review.
    public func runReviewedBuild(
        _ start: BNStartBuild, generation: Int, expectedHostID: String
    ) async throws -> BNCommandResult {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.startBuild(start), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        return reply
    }

    /// One receipt lookup. A reconnect must never resume a tap from an earlier visit.
    public func listAsks(generation: Int, expectedHostID: String) async throws -> [BNAsk] {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        let reply = try await enqueue(.listAsks(BNListAsks()), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac could not check this build. Check Asks.")
        }
        guard case .asks(let list) = reply.result, list.asks.count <= Limits.asksListMax else {
            throw Self.otherKind
        }
        return list.asks
    }

    /// The user confirmed one revision on one Mac. Losing the connection
    /// means we must check the list again before offering another attempt.
    public func deleteIdea(_ request: BNDeleteIdea, generation: Int, expectedHostID: String) async throws {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard let revision = BNDeleteIdea(savedID: request.ideaID, createdMs: request.createdMs, editedMs: request.editedMs),
              revision == request else {
            throw CommandError(code: .invalidArgument, message: "Check the latest saved idea on this Mac.")
        }
        let reply = try await enqueue(.deleteIdea(revision), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            let reason = switch error.code {
            case .notFound: "This idea is no longer available on this Mac."
            case .failedPrecondition: "The idea changed or a build is starting. Refresh and check again."
            default: "The Mac could not confirm deletion. Refresh to check the saved idea."
            }
            throw CommandError(code: error.code, message: reason)
        }
        guard case .done = reply.result else { throw Self.otherKind }
    }

    /// Pin decisions apply to the observed revision on this connection only.
    public func setWorkspacePin(
        _ expected: BNWorkspace, pinned: Bool, generation: Int, expectedHostID: String
    ) async throws -> BNWorkspace {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard expected.acceptsPinChange else {
            throw CommandError(code: .invalidArgument, message: "Check the latest workspace on this Mac.")
        }
        var request = BNSetWorkspacePin()
        request.workspaceID = expected.workspaceID
        request.createdMs = expected.createdMs
        request.expectedChangedMs = expected.pin.changedMs
        request.pinned = pinned
        let reply = try await enqueue(.setWorkspacePin(request), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac could not confirm the pin change. Check the workspace.")
        }
        guard case .workspace(let workspace) = reply.result,
              workspace.acceptsPinChange, workspace.samePinTarget(as: expected),
              workspace.hasPin, workspace.pin.pinned == pinned,
              workspace.pin.changedMs > request.expectedChangedMs || workspace.pin == expected.pin
        else { throw Self.otherKind }
        return workspace
    }

    /// Restore the drawer selection only on the connection that showed it. The caller
    /// rechecks the archive timestamp before dispatch since the wire takes just an ID.
    public func restoreWorkspace(_ expected: BNWorkspace, generation: Int, expectedHostID: String) async throws -> BNWorkspace {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard !expected.workspaceID.isEmpty, !expected.projectID.isEmpty,
              !expected.workspaceID.contains(where: \.isWhitespace), !expected.projectID.contains(where: \.isWhitespace),
              expected.archivedMs > 0, !expected.branch.isEmpty,
              expected.movedToHostID.isEmpty, expected.movedMs == 0, expected.moveID.isEmpty,
              expected.state == .archived || (expected.state == .restoring && expected.hasError) else {
            throw CommandError(code: .invalidArgument, message: "Check the latest archive on this Mac.")
        }
        var request = BNRestoreWorkspace()
        request.workspaceID = expected.workspaceID
        let reply = try await enqueue(.restoreWorkspace(request), id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac could not confirm the restore. Check the workspace.")
        }
        guard case .workspace(let workspace) = reply.result,
              workspace.workspaceID.utf8.elementsEqual(expected.workspaceID.utf8),
              workspace.projectID.utf8.elementsEqual(expected.projectID.utf8),
              workspace.createdMs == expected.createdMs,
              workspace.branch.utf8.elementsEqual(expected.branch.utf8),
              workspace.state == .ready, !workspace.hasError, workspace.archivedMs == 0,
              workspace.movedToHostID.isEmpty, workspace.movedMs == 0, workspace.moveID.isEmpty else { throw Self.otherKind }
        return workspace
    }

    /// Acknowledge only the recorded failure that was visible at the time of the press.
    public func setFailureAside(_ expected: BNChat, generation: Int, expectedHostID: String) async throws {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard expected.canSetFailureAside else {
            throw CommandError(code: .failedPrecondition, message: "This failure can no longer be set aside.")
        }
        var action = BNCheckedChatAction()
        action.expected = expected
        action.setFailureAside = true
        try await checkedChatAction(action, generation: generation)
    }

    /// The host compares the displayed chat under its lock. An older host must never get an unchecked action.
    public func checkedChatAction(_ request: BNCheckedChatAction, generation: Int) async throws {
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        let reply = try await enqueue(.checkedChatAction(request), id: BastionID.make(), boundTo: generation)
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        if case .error(let error) = reply.result { throw CommandError(code: error.code, message: error.message) }
        guard case .done = reply.result else { throw Self.otherKind }
    }

    public func setResetDefault(_ policy: ResetDefault, generation: Int) async throws -> BNOrganization {
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        guard connectionVersion == Limits.protocolVersion else {
            throw CommandError(code: .failedPrecondition, message: "Update Bastion on the Mac to change automatic restarts.")
        }
        let reply = try await enqueue(.setResetDefault(policy.request), id: BastionID.make(), boundTo: generation)
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac declined the change. Review the current restart setting.")
        }
        guard case .organization(let updated) = reply.result, policy.matches(updated) else {
            throw CommandError(code: .internal, message: "The Mac did not confirm the requested restart setting.")
        }
        return updated
    }

    public func setAccountChange(_ policy: AccountSwitch, generation: Int) async throws -> BNOrganization {
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        guard connectionVersion == Limits.protocolVersion else {
            throw CommandError(code: .failedPrecondition, message: "Update Bastion on the Mac to change account switching.")
        }
        let reply = try await enqueue(.setAccountChange(policy.request), id: BastionID.make(), boundTo: generation)
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac declined the change. Review the current account order.")
        }
        guard case .organization(let updated) = reply.result, policy.matches(updated) else {
            throw CommandError(code: .internal, message: "The Mac did not confirm the requested switching policy.")
        }
        return updated
    }

    public func preferClaudeAccount(_ request: BNPreferClaudeAccount, generation: Int) async throws -> BNOrganization {
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        guard connectionVersion == Limits.protocolVersion else {
            throw CommandError(code: .failedPrecondition, message: "Update Bastion on the Mac to choose an account.")
        }
        guard let expected = request.preferredOrder else {
            throw CommandError(code: .invalidArgument, message: "Choose an account from the current list.")
        }
        let reply = try await enqueue(.preferClaudeAccount(request), id: BastionID.make(), boundTo: generation)
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac declined the account change. Check the latest list.")
        }
        guard case .organization(let updated) = reply.result, updated.organizationID == request.organizationID,
              updated.name.utf8.elementsEqual(request.organizationName.utf8), updated.accounts == expected else {
            throw CommandError(code: .internal, message: "The Mac did not confirm the requested order. Check the latest list.")
        }
        return updated
    }

    /// Data consent expires on disconnect, including for a part awaiting its acknowledgement.
    public func uploadDataAttachment(_ part: BNUploadAttachment, generation: Int) async throws -> BNUploadStatus {
        let reply = try await enqueue(.uploadAttachment(part), id: BastionID.make(), boundTo: generation)
        if case .error(let error) = reply.result { throw CommandError(code: error.code, message: error.message) }
        guard case .upload(let status) = reply.result,
              status.received >= part.offset, status.received - part.offset == UInt64(part.data.count), status.complete == part.last,
              part.last ? status.path == ".context/attachments/\(part.uploadID)/\(part.name)" : status.path.isEmpty
        else { throw CommandError(code: .internal, message: "The host did not confirm the requested attachment.") }
        return status
    }

    /// A Ship review prompt belongs to the branch and chat that were confirmed on this connection.
    public func sendReviewPrompt(_ prompt: BNSendPrompt, generation: Int) async throws -> BNPromptStatus {
        let reply = try await enqueue(.sendPrompt(prompt), id: BastionID.make(), boundTo: generation)
        if case .error(let error) = reply.result { throw CommandError(code: error.code, message: error.message) }
        guard case .prompt(let status) = reply.result, status.promptID == prompt.promptID else {
            throw CommandError(code: .internal, message: "The Mac did not confirm the requested prompt.")
        }
        return status
    }

    /// A delayed edit of a group could otherwise recreate it after removal.
    public func runWorkspaceGroup(_ command: BNCommand.OneOf_Body, generation: Int) async throws -> BNCommandResult.OneOf_Result {
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        guard connectionVersion == Limits.protocolVersion else {
            throw CommandError(code: .invalidArgument, message: "Update this host to use workspace groups.")
        }
        switch command {
        case .upsertWorkspaceGroup, .removeWorkspaceGroup, .reorderWorkspaceGroups, .setWorkspaceGroup:
            break
        default:
            throw CommandError(code: .invalidArgument, message: "This command cannot edit a workspace group.")
        }
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        guard let result = reply.result else { throw CommandError(code: .internal, message: "The host sent no group result.") }
        if case .error(let error) = result { throw CommandError(code: error.code, message: error.message) }
        return result
    }

    /// A Keep awake change is only valid on the connection that supplied the displayed health.
    public func machineHealth(setting: BNKeepAwake?, generation: Int) async throws -> BNMachineHealth {
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        guard connectionVersion == Limits.protocolVersion else {
            throw CommandError(code: .invalidArgument, message: "Update this host to check its sleep settings.")
        }
        let command: BNCommand.OneOf_Body
        if let setting {
            guard MachineHealthWords.keepAwakeChoices.contains(where: { $0.value == setting }) else {
                throw CommandError(code: .invalidArgument, message: "Choose an available Keep awake setting.")
            }
            command = .setKeepAwake(.with { $0.keepAwake = setting })
        } else {
            command = .readMachineHealth(BNReadMachineHealth())
        }
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        if case .error(let error) = reply.result { throw CommandError(code: error.code, message: error.message) }
        guard case .machineHealth(let health) = reply.result else {
            throw CommandError(code: .internal, message: "The host sent no machine health report.")
        }
        if let setting, health.os != "macos" || health.keepAwake != setting {
            throw CommandError(code: .internal, message: "The Mac did not confirm the requested Keep awake setting.")
        }
        return health
    }

    /// An execution plan must run only on the connection the owner confirmed.
    public func runDataQuery(_ request: BNRunDataQuery, generation: Int) async throws -> BNDataResult {
        try await boundDataResult(.runDataQuery(request), generation: generation)
    }

    /// A primary key belongs to the table displayed by this connection.
    public func readDataCell(_ request: BNReadDataCell, generation: Int) async throws -> BNDataResult {
        try await boundDataResult(.readDataCell(request), generation: generation)
    }

    private func boundDataResult(_ command: BNCommand.OneOf_Body, generation: Int) async throws -> BNDataResult {
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        guard connectionVersion == Limits.protocolVersion else {
            throw CommandError(code: .invalidArgument, message: "This command needs protocol 2.")
        }
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        if case .error(let error) = reply.result { throw CommandError(code: error.code, message: error.message) }
        guard case .dataResult(let result) = reply.result else {
            throw CommandError(code: .internal, message: "The host returned an unexpected database result.")
        }
        return result
    }

    /// The shell requested in Machines belongs to this visit and this connection.
    /// Its home folder is the host's default, never a path supplied by the app.
    public func openMachineTerminal(generation: Int) async throws -> BNTerminalInfo {
        let reply = try await enqueue(.openTerminal(BNOpenTerminal()), id: BastionID.make(), boundTo: generation)
        guard generation == chatActionGeneration else { throw ConnectionError.stopped }
        if case .error(let error) = reply.result { throw CommandError(code: error.code, message: error.message) }
        guard case .terminal(let terminal) = reply.result, Self.newMachineTerminal(terminal) else {
            throw CommandError(code: .internal, message: "The host did not confirm a new terminal.")
        }
        return terminal
    }

    private static func newMachineTerminal(_ terminal: BNTerminalInfo) -> Bool {
        BastionID.isValid(terminal.terminalID) && terminal.state == .running && terminal.workspaceID.isEmpty
            && terminal.name.isEmpty && terminal.folder.isEmpty && !terminal.hasExit && terminal.restarts == 0
            && terminal.createdMs > 0
    }

    /// A terminal action ends at disconnect, even if the same host comes back.
    private func checkMachineTerminal(_ generation: Int, host: String) throws {
        try Task.checkCancellation()
        try checkTarget(generation, host)
        guard supportsTerminals else {
            throw CommandError(code: .failedPrecondition, message: "Terminals are unavailable on this Mac.")
        }
    }

    public func openMachineTerminal(generation: Int, expectedHostID: String) async throws -> BNTerminalInfo {
        try checkMachineTerminal(generation, host: expectedHostID)
        let info = try await openMachineTerminal(generation: generation)
        try checkMachineTerminal(generation, host: expectedHostID)
        return info
    }

    /// Run belongs to one review and one connection. A lost reply never triggers a second launch.
    public func runWorkspaceCommand(
        _ request: WorkspaceRunRequest, generation: Int, expectedHostID: String
    ) async throws -> BNTerminalInfo {
        guard BastionID.isValid(expectedHostID) else { throw ConnectionError.stopped }
        try checkMachineTerminal(generation, host: expectedHostID)
        let reply = try await enqueue(.runWorkspaceCommand(request.target), id: BastionID.make(), boundTo: generation)
        try checkMachineTerminal(generation, host: expectedHostID)
        let message = "Run could not be confirmed. Check Terminals before trying again."
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: message)
        }
        let sizes = Limits.minTerminalSize...Limits.maxTerminalSize
        guard reply.unknownFields.data.isEmpty, case .terminal(let terminal) = reply.result,
              terminal.unknownFields.data.isEmpty, BastionID.isValid(terminal.terminalID),
              terminal.workspaceID == request.target.target.workspaceID, terminal.name == "Run",
              terminal.state == .running, terminal.folder.isEmpty, !terminal.hasExit, terminal.restarts == 0,
              terminal.epoch == 1, BranchHistory.validTime(terminal.createdMs),
              sizes.contains(Int(terminal.cols)), sizes.contains(Int(terminal.rows)) else {
            throw CommandError(code: .internal, message: message)
        }
        return terminal
    }

    /// A Check can modify files. Never resend it or trust a report from a previous connection.
    public func checkWorkspaceCommand(
        _ request: WorkspaceRunRequest, against history: BranchHistory, generation: Int, expectedHostID: String
    ) async throws {
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard BastionID.isValid(expectedHostID), history.hostID.utf8.elementsEqual(expectedHostID.utf8),
              history.checkSource?.connection == branchSourceID, history.checkSource?.generation == generation else {
            throw ConnectionError.stopped
        }
        guard history.request.matches(request.target.target),
              BranchHistory.objectID(history.head), BranchHistory.objectID(history.base),
              history.head.utf8.count == history.base.utf8.count else {
            throw CommandError(code: .failedPrecondition, message: "Review the current workspace and branch before Check.")
        }
        let check = BNCheckWorkspaceCommand.with {
            $0.run = request.target
            $0.head = history.head
            $0.base = history.base
        }
        let id = BastionID.make()
        let reply = try await enqueue(.checkWorkspaceCommand(check), id: id, boundTo: generation)
        try Task.checkCancellation()
        try checkTarget(generation, expectedHostID)
        guard reply.commandID == id, reply.unknownFields.data.isEmpty else {
            throw WorkspaceRunRequest.unconfirmedCheck
        }
        if case .error(let error) = reply.result { throw WorkspaceRunRequest.checkRefusal(error) }
        guard case .done(let done) = reply.result, done.unknownFields.data.isEmpty else {
            throw WorkspaceRunRequest.unconfirmedCheck
        }
    }

    public func watchMachineTerminal(_ terminal: BNTerminalInfo, generation: Int, expectedHostID: String, visit: UUID) throws {
        try checkMachineTerminal(generation, host: expectedHostID)
        let id = terminal.terminalID
        guard Self.newMachineTerminal(terminal), watches[id] == nil else { throw ConnectionError.stopped }
        var watch = Watch()
        watch.visit = (visit, terminal.epoch, terminal.createdMs)
        watches[id] = watch
        subscribe(id)
        guard watches[id]?.handle != nil else {
            watches[id] = nil
            throw ConnectionError.stopped
        }
    }

    private func activeVisit(_ terminalID: String, _ visit: UUID) throws -> Watch {
        try Task.checkCancellation()
        guard state == .ready, let watch = watches[terminalID], let owner = watch.visit, owner.id == visit,
              watch.handle != nil, watch.lastEpoch == owner.epoch else { throw ConnectionError.stopped }
        return watch
    }

    public func sendMachineTerminalInput(_ bytes: Data, to terminalID: String, visit: UUID) throws {
        _ = try activeVisit(terminalID, visit)
        queueInput(bytes, to: terminalID)
    }

    public func resizeMachineTerminal(_ resize: BNResizeTerminal, visit: UUID) async throws {
        let id = resize.terminalID
        _ = try activeVisit(id, visit)
        let reply = try await enqueue(.resizeTerminal(resize), id: BastionID.make(), boundTo: generation)
        let current = try activeVisit(id, visit)
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac could not resize this terminal.")
        }
        guard case .terminal(let terminal) = reply.result, Self.newMachineTerminal(terminal),
              terminal.terminalID == id, terminal.epoch == current.visit?.epoch,
              terminal.createdMs == current.visit?.created else { throw Self.otherKind }
    }

    public func unwatchMachineTerminal(_ terminalID: String, visit: UUID) {
        guard watches[terminalID]?.visit?.id == visit else { return }
        removeTerminalWatch(terminalID)
    }

    /// A Dashboard answer belongs to the connection whose live watch showed the request.
    public func answerApproval(
        _ requestID: String, in chatID: String, decision: BNApprovalOption, choiceID: String = "", generation: Int
    ) async throws {
        try Task.checkCancellation()
        guard chatActionGeneration == generation else { throw ConnectionError.stopped }
        guard !chatID.isEmpty, !requestID.isEmpty,
              [.allowOnce, .allowSession, .allowAlways, .deny, .denyAndStop].contains(decision) else {
            throw CommandError(code: .invalidArgument, message: "Review this request again before answering.")
        }
        let command = Self.approvalCommand(requestID, in: chatID, decision: decision, message: "", choiceID: choiceID)
        let reply = try await enqueue(command, id: BastionID.make(), boundTo: generation)
        try Task.checkCancellation()
        guard chatActionGeneration == generation else { throw ConnectionError.stopped }
        if case .error(let error) = reply.result {
            throw CommandError(code: error.code, message: "The Mac could not confirm the answer. Check the chat.")
        }
        guard case .done = reply.result else { throw Self.otherKind }
    }

    /// The same one-day tolerance as the Chief clocks. Missing time differs from zero skew.
    public static func verifiedHostClockOffset(hostTimeMs: UInt64, now: Date) -> TimeInterval? {
        guard hostTimeMs > 0 else { return nil }
        let offset = Double(hostTimeMs) / 1000 - now.timeIntervalSince1970
        return validHostClockOffset(offset) ? offset : nil
    }

    static func validHostClockOffset(_ offset: TimeInterval) -> Bool {
        offset.isFinite && abs(offset) <= 86_400
    }

    /// Synchronous on this actor. A pending replay, even of a single event, invalidates the displayed time.
    public func liveChatTimeMs(_ chatID: String, sequence: UInt64, generation: Int, expectedHostID: String) -> UInt64? {
        guard !expectedHostID.isEmpty, !expectedHostID.contains(where: \.isWhitespace),
              expectedHostID.utf8.elementsEqual(welcomeHostID.utf8), let verifiedOffset,
              currentChat(chatID, sequence: sequence, generation: generation) else { return nil }
        let ms = (Date().timeIntervalSince1970 + verifiedOffset) * 1000
        return UInt64(exactly: ms.rounded(.down))
    }

    private func currentChat(_ chatID: String, sequence: UInt64, generation: Int) -> Bool {
        guard chatActionGeneration == generation, sequence > 0,
              let watch = chats[chatID], let handle = watch.handle,
              chatHandles[handle]?.utf8.elementsEqual(chatID.utf8) == true,
              watch.epoch != nil, !watch.catchingUp, watch.replayEnd == nil,
              watch.cursor.seq == sequence else { return false }
        if let expected = deviceConfig?.expectedHostID {
            guard !expected.isEmpty, expected.utf8.elementsEqual(welcomeHostID.utf8) else { return false }
        }
        return true
    }

    /// A followed approval is actionable only while this very subscription
    /// still ends at the event the owner saw. An event may already be queued
    /// on the main actor when the click reaches the connection.
    public func answerApproval(
        _ requestID: String, in chatID: String, decision: BNApprovalOption, choiceID: String = "",
        generation: Int, sequence: UInt64
    ) async throws {
        guard currentChat(chatID, sequence: sequence, generation: generation) else { throw ConnectionError.stopped }
        try await answerApproval(requestID, in: chatID, decision: decision, choiceID: choiceID, generation: generation)
    }

    /// The project sheet follows clone steps by ID. Its reviewed destination
    /// belongs to one live connection, including on protocol 1.
    public func runRepositoryCommand(
        _ command: BNCommand.OneOf_Body, id: String, generation: Int, expectedHostID: String
    ) async throws -> BNCommandResult {
        try Task.checkCancellation()
        switch command {
        case .listRepos, .listFolder, .openProject, .cloneProject, .createProject, .createGitLogin, .updateOrganization:
            break
        default:
            throw CommandError(code: .invalidArgument, message: "Choose a project sheet command.")
        }
        guard BastionID.isValid(id), commands[id] == nil else {
            throw CommandError(code: .invalidArgument, message: "Use a new project command ID.")
        }
        try checkLiveTarget(generation, expectedHostID)
        guard let version = connectionVersion, (Limits.protocolVersionMin...Limits.protocolVersion).contains(version) else {
            throw ConnectionError.stopped
        }
        let reply = try await enqueue(command, id: id, boundTo: generation)
        try Task.checkCancellation()
        try checkLiveTarget(generation, expectedHostID)
        guard connectionVersion == version else { throw ConnectionError.stopped }
        guard reply.commandID == id else { throw Self.otherKind }
        return reply
    }

    /// The first-message flow opts out of replay for these commands.
    /// Each step depends on the state confirmed by the preceding one.
    public func runWorkspaceStart(_ command: BNCommand.OneOf_Body, generation: Int) async throws -> BNCommandResult {
        switch command {
        case .createWorkspace, .createChat, .sendPrompt:
            return try await enqueue(command, id: BastionID.make(), boundTo: generation)
        default:
            throw CommandError(code: .invalidArgument, message: "This command cannot start a workspace.")
        }
    }

    /// Sends a command and waits for its result. Replayable commands keep
    /// their ID over a reconnect. Vault writes, checked chat actions, and
    /// explicit Data queries and cancellations require a ready connection
    /// and fail if it drops before the reply. A command whose frame
    /// would pass `Limits.maxMessageFrame` throws `FrameError.tooLarge` at
    /// once, and nothing of it is sent or kept. With
    /// `Limits.commandsWaitingMax` commands waiting already it throws
    /// `ConnectionError.tooManyCommands` at once, the same way. A caller that
    /// is cancelled gets `CancellationError`, and its command is dropped: it
    /// is not sent again after a reconnect. `id` is the command's
    /// `command_id`: a caller that follows the command's live steps (part 17,
    /// `HostState.commandSteps`) makes it first.
    public func run(_ command: BNCommand.OneOf_Body, id: String = BastionID.make()) async throws -> BNCommandResult {
        if case .setApprovalMode(let change) = command, change.mode == .approveAll {
            throw CommandError(code: .failedPrecondition, message: "Approve all requires the connection that showed this agent.")
        }
        if case .deleteIdea = command {
            throw CommandError(code: .failedPrecondition, message: "Deleting a saved idea requires its current connection.")
        }
        switch command {
        case .checkAgentServerCopy:
            throw CommandError(code: .failedPrecondition, message: "Review server copies on the current Mac connection.")
        case .mcpHeaderKeys:
            throw CommandError(code: .failedPrecondition, message: "Header keys require the current Mac connection.")
        case .readRecentTurns:
            throw CommandError(code: .failedPrecondition, message: "Recent turns require the current Mac connection.")
        case .readProjectMerges:
            throw CommandError(code: .failedPrecondition, message: "GitHub merges require the current Mac connection.")
        case .startReportedPlan, .changeReportedPlan, .resolveWorkerAttempt, .readChiefWork, .changeChiefRequest:
            throw CommandError(code: .failedPrecondition, message: "Review Chief work on the current Mac connection.")
        case .readChiefAnswers, .answerCurrentChiefItem:
            throw CommandError(code: .failedPrecondition, message: "Chief answers require the current Mac connection.")
        case .readProjectPrompt, .setProjectPrompt:
            throw CommandError(code: .failedPrecondition, message: "Project instructions require the current Mac connection.")
        case .readClaudeNewChatMode, .setClaudeNewChatMode:
            throw CommandError(code: .failedPrecondition, message: "New chat settings require the current Mac connection.")
        case .readResetWindow, .setResetWindow:
            throw CommandError(code: .failedPrecondition, message: "The longest wait requires the current Mac connection.")
        case .runWorkspaceCommand:
            throw CommandError(code: .failedPrecondition, message: "Review Run on the current Mac connection.")
        case .checkWorkspaceCommand:
            throw CommandError(code: .failedPrecondition, message: "Review Check on the current Mac connection.")
        case .reopenCurrentTest:
            throw CommandError(code: .failedPrecondition, message: "Reopen requires the current Mac connection.")
        case .readWorkspaceActivity:
            throw CommandError(code: .failedPrecondition, message: "Workspace activity requires the current Mac connection.")
        case .readHabitActivity:
            throw CommandError(code: .failedPrecondition, message: "Activity requires the current Mac connection.")
        case .listOwnerMemories, .changeOwnerMemory:
            throw CommandError(code: .failedPrecondition, message: "Memory requires the current Mac connection.")
        case .listRedisSources, .scanRedis, .readRedisKey, .readRedisEntries, .readRedisStream, .readRedisServer,
             .readRedisSlowLog, .readRedisMetadata:
            throw CommandError(code: .failedPrecondition, message: "A Redis read requires the current Mac connection.")
        case .readWorkspaceArtifact, .listSavedArtifacts, .readSavedArtifact, .changeSavedArtifact,
             .listArchivedArtifacts, .readArchivedArtifact, .saveArchivedArtifact:
            throw CommandError(code: .failedPrecondition, message: "Opening a page requires its current connection.")
        default: break
        }
        return try await enqueue(command, id: id, boundTo: nil)
    }

    private func enqueue(_ command: BNCommand.OneOf_Body, id: String, boundTo expected: Int?) async throws -> BNCommandResult {
        switch command {
        case .listAgentInventory, .agentInventoryAction: serverCopy?.visit = UUID()
        default: break
        }
        var message = BNClientMessage()
        message.command.commandID = id
        message.command.body = command
        // Made before the command waits: a frame that cannot leave gets no
        // result, so a waiter for it would wait until `stop`.
        let frame = try FrameCodec.encode(message)
        // The engine closes a connection that has one more waiting, and the
        // burst of `becomeReady` would then close every new connection too.
        guard commands.count < Limits.commandsWaitingMax else { throw ConnectionError.tooManyCommands }
        commandsMade += 1
        let number = commandsMade
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                // Cancelled before it could wait: nothing is kept.
                guard !Task.isCancelled else { return waiter.resume(throwing: CancellationError()) }
                let delivery: PendingCommand.Delivery
                switch command {
                case .setVaultKey, .removeVaultKey, .changeVaultPool, .setVoiceProvider, .removeVoiceProvider:
                    guard state == .ready, expected == nil || generation == expected else {
                        return waiter.resume(throwing: VaultWriteError.offline)
                    }
                    delivery = .vaultWrite
                case .runDataQuery, .stopDataRun:
                    guard state == .ready, expected == nil || generation == expected else {
                        return waiter.resume(throwing: ConnectionError.stopped)
                    }
                    delivery = .connectionBound
                case .checkedChatAction:
                    guard state == .ready, expected == nil || generation == expected else {
                        return waiter.resume(throwing: ConnectionError.stopped)
                    }
                    guard connectionVersion == Limits.protocolVersion else {
                        return waiter.resume(throwing: CommandError(code: .invalidArgument, message: "Update Bastion on the host to control agents here."))
                    }
                    delivery = .connectionBound
                case _ where expected != nil:
                    guard chatActionGeneration == expected else { return waiter.resume(throwing: ConnectionError.stopped) }
                    delivery = .connectionBound
                default: delivery = .replay(frame)
                }
                commands[id] = PendingCommand(number: number, delivery: delivery, waiter: waiter)
                if state == .ready { send(frame) }
            }
        } onCancel: {
            Task { await self.dropCommand(id) }
        }
    }

    /// The caller of a command was cancelled: it waits no more, and the
    /// command is not sent again. A result that comes later is dropped.
    private func dropCommand(_ id: String) {
        commands.removeValue(forKey: id)?.waiter.resume(throwing: CancellationError())
    }

    /// Follows the output of a terminal, and resumes it after each reconnect.
    public func watchTerminal(_ terminalID: String) {
        guard watches[terminalID] == nil else { return }
        watches[terminalID] = Watch()
        if state == .ready { subscribe(terminalID) }
    }

    public func unwatchTerminal(_ terminalID: String) {
        guard watches[terminalID]?.visit == nil else { return }
        removeTerminalWatch(terminalID)
    }

    private func removeTerminalWatch(_ terminalID: String) {
        guard let watch = watches.removeValue(forKey: terminalID) else { return }
        if let handle = watch.handle {
            handles[handle] = nil
            sendUnsubscribe(handle)
        }
    }

    /// Follows the events of a chat, and resumes the stream from the last
    /// event that the app got after each reconnect. `chatEvents` then gives
    /// a reset, and the events of the chat.
    public func watchChat(_ chatID: String) {
        guard chats[chatID] == nil else { return }
        chats[chatID] = ChatWatch()
        emitChat.yield(.catchingUp(chatID: chatID, true))
        if state == .ready { subscribeChat(chatID) }
    }

    public func unwatchChat(_ chatID: String) {
        guard let watch = chats.removeValue(forKey: chatID) else { return }
        if let handle = watch.handle {
            chatHandles[handle] = nil
            sendUnsubscribe(handle)
        }
    }

    /// Follows the `git:` stream of a workspace, and subscribes again after
    /// each reconnect. `gitEvents` then gives its state, whole, at each change.
    public func watchGit(_ workspaceID: String) {
        guard gits[workspaceID] == nil else { return }
        gits[workspaceID] = .some(nil)
        if state == .ready { subscribeGit(workspaceID) }
    }

    public func unwatchGit(_ workspaceID: String) {
        guard let handle = gits.removeValue(forKey: workspaceID) else { return }
        if let handle {
            gitHandles[handle] = nil
            sendUnsubscribe(handle)
        }
    }

    /// Input for a terminal, under the rules of CONTRACTS.md section 12.
    public func sendInput(_ bytes: Data, to terminalID: String) {
        guard let watch = watches[terminalID], watch.visit == nil else { return }
        queueInput(bytes, to: terminalID)
    }

    private func queueInput(_ bytes: Data, to terminalID: String) {
        watches[terminalID]?.input.enqueue(bytes, now: Self.now())
        flushInput(terminalID)
    }

    /// Card A1101 (CONTRACTS-11.md 3.1). One part of a talk: subscribes
    /// `talk:<talkID>` with no position on a new handle. A new ID starts a
    /// talk, the ID of a past talk resumes it. The reset and each
    /// `TalkEvent` of that handle go to `events`; `stream_error` gives
    /// `failed`, the end of the connection `lost`. The talk is never put back
    /// at the next connection. On a connection that is not ready, `events`
    /// gives `lost` at once and nothing is sent.
    public func talk(_ talkID: String) -> TalkLink {
        listen(on: .talk(talkID))
    }

    /// Permission may return after a reconnect. Check the original selection in the same actor turn as listen.
    public func talk(_ talkID: String, generation: Int, expectedHostID: String) throws -> TalkLink {
        try Task.checkCancellation()
        guard BastionID.isValid(talkID) else { throw ConnectionError.stopped }
        try checkTarget(generation, expectedHostID)
        return talk(talkID)
    }

    /// Part 28 (CONTRACTS-28.md 2). One dictation: subscribes
    /// `dictate:<a new ID>` as `talk` subscribes a talk, with the same
    /// events. `finish` sends done.
    public func dictate() -> TalkLink {
        listen(on: .dictate(BastionID.make()))
    }

    /// A `talk:` or `dictate:` stream on a new handle.
    private func listen(on stream: StreamName) -> TalkLink {
        let (events, emit) = AsyncStream<TalkStreamEvent>.makeStream()
        let (pieces, mic) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(Self.micWaiting))
        guard state == .ready, let handle = takeHandle() else {
            emit.yield(.lost)
            emit.finish()
            mic.finish()
            return TalkLink(events: events, send: { _ in }, stop: {})
        }
        talksMade += 1
        let number = talksMade
        // The mic comes from the audio thread, which must never wait for this actor.
        Task { [weak self] in
            for await pcm in pieces { await self?.sendTalkAudio(pcm, handle: handle, number: number) }
        }
        talks[handle] = TalkWatch(number: number, emit: emit, mic: mic)
        var message = BNClientMessage()
        message.subscribe.handle = UInt32(handle)
        message.subscribe.stream = stream.name
        send(message)
        return TalkLink(
            events: events, send: { if !$0.isEmpty { mic.yield($0) } },
            stop: { [weak self] in Task { await self?.stopTalk(handle: handle, number: number) } },
            // Through the queue of the mic: done never passes a piece sent before it.
            finish: { mic.yield(Data()) })
    }

    // MARK: - The life of one connection

    /// The loop of one `start`: wait, dial, serve the connection to its end,
    /// and again. `mine` is the number of that start. After each wait the
    /// loop looks if it is still the current one (`runNumber`).
    private func keepConnected(_ mine: Int) async {
        var attempt = 0
        while mine == runNumber {
            let delay = timing.reconnectDelays.isEmpty ? 0 : timing.reconnectDelays[min(attempt, timing.reconnectDelays.count - 1)]
            if delay > 0 {
                // A wait that `dialNow` can end. `stop` cancels the run loop, and so the wait.
                let wait = Task { _ = try? await Task.sleep(for: .seconds(delay)) }
                reconnectWait = wait
                await withTaskCancellationHandler { await wait.value } onCancel: { wait.cancel() }
                if mine == runNumber { reconnectWait = nil }
            }
            guard mine == runNumber else { return }
            attempt += 1
            set(.connecting)
            var dialed: (any Transport)?
            var readySince: ContinuousClock.Instant?
            var refusal: BNRejectCode?
            /// A keyed failure that stops the loop until the owner acts, with
            /// the state to show: `keyMissing`, or `disconnected` for rows 2 and 13.
            var stopIn: ConnectionState?
            var unverified = false
            do {
                if case .keyed(let keyed) = proof { try KeyedHandshake.beforeDial(try keyedEndpoint(), hasTailnet: keyed.hasTailnet) }
                let transport = try await dialer.dial()
                dialed = transport
                guard mine == runNumber else { throw ConnectionError.stopped }
                self.transport = transport
                set(.handshaking)
                let welcome: BNWelcome
                switch proof {
                case .token: welcome = try await handshake(on: transport)
                case .keyed(let keyed):
                    welcome = try await KeyedHandshake.run(
                        on: transport, credentials: keyed, endpoint: try keyedEndpoint(), sessionID: sessionID, timeout: timing.handshakeTimeout)
                }
                try checkVersion(welcome)
                guard mine == runNumber else { throw ConnectionError.stopped }
                becomeReady(on: transport, welcome: welcome)
                readySince = .now
                while mine == runNumber {
                    // A slow view slows the socket: nothing is read while too much output waits for the app.
                    await hold.untilUnderLimit()
                    guard mine == runNumber, let frame = try await transport.receive(), mine == runNumber else { break }
                    handle(frame)
                }
            } catch let refused as Refused {
                if mine == runNumber { lastReject = refused.reject }
                refusal = refused.reject.code
            } catch let failure as KeyedHandshakeFailure {
                if mine == runNumber {
                    note(failure.cause)
                    hostRow = failure.row
                    switch failure.row {
                    case .unverified: unverified = true
                    case .keyMissing: stopIn = .keyMissing
                    case .noTailnet, .secureStorage: stopIn = .disconnected
                    case .updateThisApp, .updateHost, .refusedUnknownCode, .unknownDevice, .revoked:
                        lastReject = failure.reject
                        refusal = failure.reject?.code ?? Self.code(of: failure.row)
                    case .forbidden, .unreachable: break
                    }
                }
            } catch {
                // A dead socket, a bad frame, a timeout, a stop: all end here.
                if mine == runNumber, !(error is CancellationError) {
                    note(Self.describe(error))
                    if case .keyed = proof { hostRow = error as? TransportError == .httpStatus(403) ? .forbidden : .unreachable }
                }
            }
            guard mine == runNumber else {
                // `stop` ended the connection already. Only the transport of this loop can still be open.
                await dialed?.close()
                return
            }
            endConnection()
            for (id, command) in commands {
                switch command.delivery {
                case .replay: continue
                case .vaultWrite: commands.removeValue(forKey: id)?.waiter.resume(throwing: VaultWriteError.unconfirmed)
                case .connectionBound: commands.removeValue(forKey: id)?.waiter.resume(throwing: ConnectionError.stopped)
                }
            }
            if let stop = refusal.map(ConnectionState.rejected) ?? stopIn {
                set(stop)
                failCommands()
                // From here a `start` makes a new run loop. This one only closes its transport.
                runner = nil
                await dialed?.close()
                return
            }
            set(unverified ? .unverified : .disconnected)
            // Only a connection that held starts the waits again.
            if let readySince, ContinuousClock.now - readySince >= .seconds(timing.stableAfter) { attempt = 0 }
            await dialed?.close()
        }
    }

    private struct Refused: Error {
        var reject: BNReject
    }

    /// Keeps the cause of a failed try for people, and logs it once.
    private func note(_ text: String) {
        if text != lastFailure { NSLog("Bastion: a connection failed: %@", text) }
        lastFailure = text
    }

    /// The URL that a keyed connection dials. A dialer with none cannot pass
    /// the address rule of CONTRACTS-7.md 3.2, so the try fails and is retried.
    private func keyedEndpoint() throws -> URL {
        guard let endpoint = dialer.endpoint else {
            throw KeyedHandshakeFailure(row: .unreachable, reject: nil, cause: "a keyed connection needs a dialer with an address")
        }
        return endpoint
    }

    /// The code of `rejected` for a keyed row that came with no reject.
    private static func code(of row: HostRow) -> BNRejectCode {
        switch row {
        case .unknownDevice: return .unknownDevice
        case .revoked: return .revoked
        case .updateThisApp, .updateHost: return .updateRequired
        default: return .unspecified
        }
    }

    /// A `welcome` whose version is outside the range that this client sent
    /// is a bad handshake (CONTRACTS-7.md 2.2, client rule 1).
    private func checkVersion(_ welcome: BNWelcome) throws {
        let lowest: UInt32
        switch proof {
        case .token: lowest = Limits.protocolVersionMin
        case .keyed: lowest = KeyedHandshake.protocolMin
        }
        guard (lowest...Limits.protocolVersion).contains(welcome.protocol) else {
            throw OutsideRange(chosen: welcome.protocol, lowest: lowest)
        }
    }

    /// A bad handshake whose cause people can read in `lastFailure`.
    private struct OutsideRange: Error, CustomStringConvertible {
        var chosen: UInt32
        var lowest: UInt32
        var description: String { "a bad handshake: the host chose protocol \(chosen), outside the range \(lowest) to \(Limits.protocolVersion) of this client" }
    }

    /// Output for the app. It is counted until the reader of `events` took it.
    private func emitOutput(_ terminalID: String, _ payload: Data) {
        hold.add(payload.count)
        emit.yield(.terminalOutput(terminalID: terminalID, bytes: Data(payload)))
    }

    /// Sends `hello` and waits for the answer. `handshakeTimeout` covers both
    /// steps: on a WebSocket that is not open yet, the send itself waits.
    private func handshake(on transport: any Transport) async throws -> BNWelcome {
        guard case .token(let credentials) = proof else { throw ConnectionError.badHandshake }
        var message = BNClientMessage()
        message.hello.protocol = Limits.protocolVersion
        message.hello.protocolMin = Limits.protocolVersionMin
        message.hello.build = credentials.build
        message.hello.deviceID = credentials.deviceID
        message.hello.token = credentials.token
        message.hello.sessionID = sessionID
        // Part 20 (CONTRACTS-8.md 20.3): this client answers `speed_probe`.
        message.hello.echoes = true
        let hello = try FrameCodec.encode(message)

        // The first result counts: the answer, an error of the transport, or the end of the time.
        let (results, result) = AsyncStream<Result<Data?, any Error>>.makeStream()
        // A send or a receive that waits does not end when its task is
        // cancelled. So this function does not wait for it: the run loop
        // closes the transport after an error, and that ends it.
        // ponytail: a transport whose send ignores its close keeps this task
        // for ever. Both transports of BastionKit end a send at the close.
        let exchange = Task {
            do {
                try await transport.send(hello)
                result.yield(.success(try await transport.receive()))
            } catch {
                result.yield(.failure(error))
            }
        }
        let timeout = timing.handshakeTimeout
        let timer = Task {
            try await Task.sleep(for: .seconds(timeout))
            result.yield(.failure(ConnectionError.handshakeTimeout))
        }
        defer {
            exchange.cancel()
            timer.cancel()
        }
        // With no result at all, the task of the run loop was cancelled: `stop`.
        var first: Result<Data?, any Error> = .failure(ConnectionError.stopped)
        for await one in results {
            first = one
            break
        }
        guard let frame = try first.get(), case .message(let answer) = try FrameCodec.decodeFromHost(frame) else { throw ConnectionError.badHandshake }
        switch answer.body {
        case .welcome(let welcome): return welcome
        case .reject(let reject): throw Refused(reject: reject)
        default: throw ConnectionError.badHandshake
        }
    }

    /// An error as a person can read it, with the domain and code of a
    /// system error (for example `NSURLErrorDomain -1004`).
    static func describe(_ error: Error) -> String {
        // The status of a refused upgrade reads better than the name of the case.
        if case TransportError.httpStatus(let code) = error { return "the host answered HTTP \(code)" }
        let system = error as NSError
        guard system.domain == NSURLErrorDomain || system.domain == NSPOSIXErrorDomain || system.domain == "kNWErrorDomainPOSIX" else {
            return "\(error)"
        }
        var text = "\(system.localizedDescription) (\(system.domain) \(system.code))"
        if let underlying = system.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += ", from \(underlying.domain) \(underlying.code)"
        }
        return text
    }

    private func becomeReady(on transport: any Transport, welcome: BNWelcome) {
        lastFailure = nil
        lastReject = nil
        hostRow = nil
        connectionVersion = welcome.protocol
        generation += 1
        let current = generation
        nextHandle = 1
        unansweredPings = 0

        let (frames, outbox) = AsyncStream<Data>.makeStream()
        self.outbox = outbox
        writer = Task {
            for await frame in frames {
                do { try await transport.send(frame) } catch {
                    await transport.close()
                    return
                }
            }
        }
        let interval = timing.pingInterval
        pinger = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { return }
                self.pingTick(generation: current)
            }
        }

        // Measured once for each connect (CONTRACTS-4.md 14.4 rule 10). A
        // host that sends no time gives no offset.
        welcomeHostID = welcome.hostID
        welcomeBuild = MachineFacts.build(welcome.build)
        supportsTerminals = welcome.features.contains("terminals")
        let now = Date()
        hostOffset = welcome.hostTimeMs == 0 ? 0 : Double(welcome.hostTimeMs) / 1000 - now.timeIntervalSince1970
        verifiedOffset = Self.verifiedHostClockOffset(hostTimeMs: welcome.hostTimeMs, now: now)
        deviceHave = nil

        set(.ready)
        emit.yield(.welcome(welcome))
        subscribeHost()
        for terminalID in watches.keys.sorted() { subscribe(terminalID) }
        for chatID in chats.keys.sorted() { subscribeChat(chatID) }
        for workspaceID in gits.keys.sorted() { subscribeGit(workspaceID) }
        // At most `Limits.commandsWaitingMax`: `run` keeps no more, so the
        // host never gets more than its queue holds.
        for pending in commands.values.sorted(by: { $0.number < $1.number }) {
            if case .replay(let frame) = pending.delivery { send(frame) }
        }
        syncDevice()
        syncPhone()
    }

    /// The end of a connection, in one step with no wait in it, so that
    /// nothing is sent into a connection that is half gone: every stream is
    /// behind until its next resume answer. Returns the transport. The caller
    /// closes it afterwards.
    @discardableResult
    private func endConnection() -> (any Transport)? {
        measuredPing = nil
        publishRoundTrip(nil)
        pinger?.cancel()
        pinger = nil
        outbox?.finish()
        outbox = nil
        writer?.cancel()
        writer = nil
        hostHandle = nil
        hostSeq = nil
        serverCopy = nil
        connectionVersion = nil
        for terminalID in watches.keys.sorted() {
            if watches[terminalID]?.visit != nil {
                watches[terminalID] = nil
                continue
            }
            streamEnded(terminalID)
            watches[terminalID]?.subscribedAfterFailure = false
        }
        handles.removeAll()
        // A chat keeps its position: the next subscribe sends it.
        for chatID in chatHandles.values { chats[chatID]?.handle = nil }
        chatHandles.removeAll()
        for chatID in chats.keys.sorted() { chatBehind(chatID) }
        for workspaceID in gitHandles.values { gits[workspaceID] = .some(nil) }
        gitHandles.removeAll()
        if deviceHandle != nil { emitDevice.yield(.disconnected) }
        deviceHandle = nil
        deviceHave = nil
        if phoneHandle != nil { emitPhone.yield(.disconnected) }
        phoneHandle = nil
        phoneHave = nil
        // A talk ends with its connection (CONTRACTS-11.md 3.5): Resume is the owner's tap.
        for handle in talks.keys.sorted() { endTalk(handle, with: .lost) }
        let ended = transport
        transport = nil
        return ended
    }

    /// The stream of a terminal ended, with its connection or alone. It has
    /// no handle, and it is behind until its next resume answer.
    private func streamEnded(_ terminalID: String) {
        guard var watch = watches[terminalID] else { return }
        if let handle = watch.handle { handles[handle] = nil }
        watch.handle = nil
        watch.deltaTo = nil
        // A snapshot that did not arrive whole is no copy at all.
        if watch.afterSnapshot != nil {
            watch.afterSnapshot = nil
            watch.snapshotLeft = 0
            watch.cursor = nil
        }
        let wasCurrent = !watch.catchingUp
        watch.catchingUp = true
        watches[terminalID] = watch
        if wasCurrent { emit.yield(.terminalCatchingUp(terminalID: terminalID, true)) }
    }

    private func set(_ new: ConnectionState) {
        guard state != new else { return }
        state = new
        emit.yield(.state(new))
    }

    private func failCommands() {
        for pending in commands.values { pending.waiter.resume(throwing: ConnectionError.stopped) }
        commands.removeAll()
    }

    // MARK: - Sending

    private func send(_ frame: Data) {
        outbox?.yield(frame)
    }

    private func send(_ message: BNClientMessage) {
        if let frame = try? FrameCodec.encode(message) { send(frame) }
    }

    /// Closes the transport of this connection. Its run loop then sees the
    /// end and connects again. The transport is taken now: a later
    /// connection is never the one that this closes.
    private func closeTransport() {
        guard let transport else { return }
        Task { await transport.close() }
    }

    private func takeHandle() -> UInt16? {
        // 65,535 subscriptions in one connection: start a new connection for more.
        guard nextHandle < UInt16.max else {
            closeTransport()
            return nil
        }
        defer { nextHandle += 1 }
        return nextHandle
    }

    private func sendUnsubscribe(_ handle: UInt16) {
        var message = BNClientMessage()
        message.unsubscribe.handle = UInt32(handle)
        send(message)
    }

    private func subscribeHost() {
        serverCopy = nil
        guard let handle = takeHandle() else { return }
        hostHandle = handle
        hostSeq = nil
        var message = BNClientMessage()
        message.subscribe.handle = UInt32(handle)
        message.subscribe.stream = StreamName.host.name
        send(message)
    }

    /// Subscribes a watched terminal with its position, on a new handle.
    private func subscribe(_ terminalID: String) {
        guard var watch = watches[terminalID], let handle = takeHandle() else { return }
        if let old = watch.handle {
            // The host sends on a handle until it is told to stop. Without
            // this, every later byte would travel one more time (CONTRACTS.md section 6.3).
            handles[old] = nil
            sendUnsubscribe(old)
        }
        watch.handle = handle
        watch.deltaTo = nil
        watch.afterSnapshot = nil
        watch.snapshotLeft = 0
        handles[handle] = terminalID
        var message = BNClientMessage()
        message.subscribe.handle = UInt32(handle)
        message.subscribe.stream = StreamName.terminal(terminalID).name
        if let cursor = watch.cursor {
            message.subscribe.position.epoch = cursor.epoch
            message.subscribe.position.at = cursor.offset
        }
        watches[terminalID] = watch
        if !watch.catchingUp {
            watches[terminalID]?.catchingUp = true
            emit.yield(.terminalCatchingUp(terminalID: terminalID, true))
        }
        send(message)
    }

    /// Subscribes a watched chat on a new handle, with the position of the
    /// last event that the app got (CONTRACTS-3.md 11.2 rule 1).
    private func subscribeChat(_ chatID: String) {
        guard var watch = chats[chatID], let handle = takeHandle() else { return }
        if let old = watch.handle {
            // An event that is still on its way on the old handle is dropped.
            chatHandles[old] = nil
            sendUnsubscribe(old)
        }
        watch.handle = handle
        chats[chatID] = watch
        chatHandles[handle] = chatID
        chatBehind(chatID)
        var message = BNClientMessage()
        message.subscribe.handle = UInt32(handle)
        message.subscribe.stream = StreamName.session(chatID).name
        if let epoch = watch.epoch {
            message.subscribe.position.epoch = epoch
            message.subscribe.position.at = watch.cursor.seq
        }
        send(message)
    }

    /// The stream of a chat waits for a new resume answer: an answer of
    /// before says nothing about it any more.
    private func chatBehind(_ chatID: String) {
        guard var watch = chats[chatID] else { return }
        watch.replayEnd = nil
        let wasCurrent = !watch.catchingUp
        watch.catchingUp = true
        chats[chatID] = watch
        if wasCurrent { emitChat.yield(.catchingUp(chatID: chatID, true)) }
    }

    /// The reader holds what the host had when it answered.
    private func chatBecameCurrent(_ chatID: String) {
        guard chats[chatID]?.catchingUp == true else { return }
        chats[chatID]?.catchingUp = false
        chats[chatID]?.replayEnd = nil
        emitChat.yield(.catchingUp(chatID: chatID, false))
    }

    /// Subscribes a watched `git:` stream on a new handle. It has no
    /// position: its state always comes whole.
    private func subscribeGit(_ workspaceID: String) {
        guard let known = gits[workspaceID], let handle = takeHandle() else { return }
        if let old = known {
            gitHandles[old] = nil
            sendUnsubscribe(old)
        }
        gits[workspaceID] = .some(handle)
        gitHandles[handle] = workspaceID
        var message = BNClientMessage()
        message.subscribe.handle = UInt32(handle)
        message.subscribe.stream = "git:\(workspaceID)"
        send(message)
    }

    // MARK: - The device tool (card A406)

    private struct DeviceConfig {
        var enabled: Bool
        var name: String
        var expectedHostID: String
    }

    /// What the device tool needs on this connection.
    private enum DeviceWant: Equatable {
        /// Registered with this name, and the `device` stream subscribed.
        case on(String)
        /// Unregistered, and no stream.
        case off
        /// The host says another ID: nothing is sent (14.2 rule 6).
        case otherHost
    }

    private static let deviceLog = Logger(subsystem: "bastion", category: "device")

    private var deviceWant: DeviceWant? {
        guard let config = deviceConfig else { return nil }
        if !config.expectedHostID.isEmpty, config.expectedHostID != welcomeHostID { return .otherHost }
        return config.enabled ? .on(config.name) : .off
    }

    /// Brings the connection to what `deviceWant` says, one command after
    /// the other. Only one runs at a time; it looks again after each step.
    private func syncDevice() {
        guard !deviceSyncing, state == .ready, deviceConfig != nil else { return }
        deviceSyncing = true
        Task { await self.syncDeviceSteps() }
    }

    private func syncDeviceSteps() async {
        defer { deviceSyncing = false }
        while state == .ready, let want = deviceWant, want != deviceHave {
            let current = generation
            switch want {
            case .otherHost:
                dropDeviceStream()
                deviceHave = .otherHost
                Self.deviceLog.error(
                    "the host says it is \(self.welcomeHostID, privacy: .public), not the host of this record: the device tool is off for it")
                emitDevice.yield(.otherHost(hostID: welcomeHostID))
            case .off:
                dropDeviceStream()
                do {
                    try await unregisterDevice()
                } catch {
                    Self.deviceLog.error("unregister_device failed: \(String(describing: error), privacy: .public)")
                }
                if current == generation { deviceHave = .off }
            case .on(let name):
                do {
                    _ = try await registerDevice(name: name)
                    // A new connection in between registers again on its own.
                    guard current == generation else { continue }
                    deviceHave = want
                    // No `device` subscribe without a register that answered.
                    if deviceHandle == nil, deviceWant == want { subscribeDevice() }
                } catch {
                    Self.deviceLog.error("register_device failed: \(String(describing: error), privacy: .public)")
                    if let refused = error as? CommandError {
                        emitDevice.yield(.ended(code: refused.code, message: refused.message))
                    }
                    // Not again on this connection: a new name or the next connection tries again.
                    if current == generation { deviceHave = want }
                }
            }
        }
    }

    private func subscribeDevice() {
        guard let handle = takeHandle() else { return }
        deviceHandle = handle
        var message = BNClientMessage()
        message.subscribe.handle = UInt32(handle)
        message.subscribe.stream = StreamName.device.name
        send(message)
    }

    private func dropDeviceStream() {
        guard let handle = deviceHandle else { return }
        deviceHandle = nil
        sendUnsubscribe(handle)
    }

    // MARK: - Phone Bridge (part 26, CONTRACTS-26.md)

    private struct PhoneBridgeConfig {
        var enabled: Bool
        var name: String
        var capabilities: [String]
    }

    private enum PhoneWant: Equatable {
        case on(String, [String])
        case off
    }

    private static let phoneLog = Logger(subsystem: "bastion", category: "phone")

    private var phoneWant: PhoneWant? {
        guard let config = phoneConfig else { return nil }
        return config.enabled ? .on(config.name, config.capabilities) : .off
    }

    private func syncPhone() {
        guard !phoneSyncing, state == .ready, phoneConfig != nil else { return }
        phoneSyncing = true
        Task { await self.syncPhoneSteps() }
    }

    private func syncPhoneSteps() async {
        defer { phoneSyncing = false }
        while state == .ready, let want = phoneWant, want != phoneHave {
            let current = generation
            switch want {
            case .off:
                dropPhoneStream()
                do {
                    try await unregisterPhone()
                } catch {
                    Self.phoneLog.error("unregister_phone failed: \(String(describing: error), privacy: .public)")
                }
                if current == generation { phoneHave = .off }
            case .on(let name, let capabilities):
                do {
                    _ = try await registerPhone(name: name, capabilities: capabilities)
                    guard current == generation else { continue }
                    phoneHave = want
                    if phoneHandle == nil, phoneWant == want { subscribePhone() }
                } catch {
                    Self.phoneLog.error("register_phone failed: \(String(describing: error), privacy: .public)")
                    if let refused = error as? CommandError {
                        emitPhone.yield(.ended(code: refused.code, message: refused.message))
                    }
                    if current == generation { phoneHave = want }
                }
            }
        }
    }

    private func subscribePhone() {
        guard let handle = takeHandle() else { return }
        phoneHandle = handle
        var message = BNClientMessage()
        message.subscribe.handle = UInt32(handle)
        message.subscribe.stream = StreamName.phone.name
        send(message)
    }

    private func dropPhoneStream() {
        guard let handle = phoneHandle else { return }
        phoneHandle = nil
        sendUnsubscribe(handle)
    }

    // MARK: - The talk (card A1101)

    /// One piece of the mic of the talk `number`, while it still runs on
    /// this connection. An empty one is the done of a dictation.
    private func sendTalkAudio(_ pcm: Data, handle: UInt16, number: Int) {
        guard state == .ready, talks[handle]?.number == number else { return }
        var message = BNClientMessage()
        message.talkAudio.handle = UInt32(handle)
        message.talkAudio.pcm = pcm
        send(message)
    }

    /// Stop of the talk `number`: its stream is unsubscribed, when it still runs.
    private func stopTalk(handle: UInt16, number: Int) {
        guard talks[handle]?.number == number else { return }
        endTalk(handle, with: nil)
        sendUnsubscribe(handle)
    }

    /// The talk of `handle` ends: `last` is its last event, and its streams end.
    private func endTalk(_ handle: UInt16, with last: TalkStreamEvent?) {
        guard let watch = talks.removeValue(forKey: handle) else { return }
        if let last { watch.emit.yield(last) }
        watch.emit.finish()
        watch.mic.finish()
    }

    /// Part 20 (CONTRACTS-8.md 20.3): the host times these to measure the link. At once, and never more than
    /// `speedChunkBytes`, whatever the host asks.
    private func echo(_ probe: BNSpeedProbe) {
        var message = BNClientMessage()
        message.speedEcho.id = probe.id
        message.speedEcho.fill = Data(count: min(Int(probe.answerBytes), Limits.speedChunkBytes))
        send(message)
    }

    private func sendPing() {
        var message = BNClientMessage()
        message.ping.nonce = UInt64.random(in: 1...UInt64.max)
        if measuredPing != nil || hold.isPaused { publishRoundTrip(nil) }
        measuredPing = hold.isPaused ? nil : (message.ping.nonce, .now, hold.pauses)
        send(message)
    }

    /// Two pings in a row with no pong: the socket is dead (CONTRACTS.md section 4.3).
    private func pingTick(generation current: Int) {
        guard current == generation, state == .ready else { return }
        // A reader that paused since the last tick did not look for a pong:
        // the pong waits behind the output in the socket. The silence is the
        // work of this client, so no ping counts as missed. A host that is
        // really gone is found when the reader reads again. A view that never
        // comes back is closed by the host (CONTRACTS.md section 4.3).
        let pauses = hold.pauses
        if hold.isPaused || pauses != readPausesAtLastTick {
            readPausesAtLastTick = pauses
            unansweredPings = 0
            sendPing()
            return
        }
        if unansweredPings >= 2 {
            closeTransport()
            return
        }
        unansweredPings += 1
        sendPing()
    }

    private func dropIfSilent(generation current: Int, pongsBefore: Int, pausesBefore: Int) {
        guard current == generation, state == .ready, pongCount == pongsBefore else { return }
        // ponytail: a probe while the reader pauses proves nothing, so it is
        // dropped. The ping timer finds a dead socket later. If a wake with a
        // flooded view shows a dead socket for too long, probe again when
        // the reader starts again.
        guard !hold.isPaused, hold.pauses == pausesBefore else { return }
        closeTransport()
    }

    /// Sends what waits, when the stream is current. Old input is dropped with a notice.
    private func flushInput(_ terminalID: String) {
        guard state == .ready, let watch = watches[terminalID], let handle = watch.handle, !watch.catchingUp, let cursor = watch.cursor else { return }
        guard let drained = watches[terminalID]?.input.drain(now: Self.now()) else { return }
        if let text = InputQueue.notice(droppedOld: drained.droppedOld) {
            emit.yield(.notice(terminalID: terminalID, text: text))
        }
        for payload in drained.payloads {
            let header = TerminalHeader(flags: FrameCodec.flagInput, stream: handle, epoch: cursor.epoch, offset: 0)
            if let frame = try? FrameCodec.encodeTerminal(header, payload: payload) { send(frame) }
        }
    }

    private func becameCurrent(_ terminalID: String) {
        guard watches[terminalID]?.catchingUp == true else { return }
        watches[terminalID]?.catchingUp = false
        watches[terminalID]?.deltaTo = nil
        watches[terminalID]?.subscribedAfterFailure = false
        emit.yield(.terminalCatchingUp(terminalID: terminalID, false))
        flushInput(terminalID)
    }

    // MARK: - Receiving

    private func handle(_ frame: Data) {
        guard let decoded = try? FrameCodec.decodeFromHost(frame) else {
            // A frame that does not decode: this host and this client do not match. Start again.
            closeTransport()
            return
        }
        switch decoded {
        case .output(let header, let payload): output(header, payload)
        case .message(let message): received(message)
        }
    }

    private func output(_ header: TerminalHeader, _ payload: Data) {
        // A frame for a handle that this client does not hold is dropped.
        guard let terminalID = handles[header.stream], var watch = watches[terminalID] else { return }
        if header.flags & FrameCodec.flagSnapshot != 0 {
            guard watch.afterSnapshot != nil, header.offset == watch.snapshotSeen, UInt64(payload.count) <= watch.snapshotLeft else {
                subscribe(terminalID)
                return
            }
            watch.snapshotSeen += UInt64(payload.count)
            watch.snapshotLeft -= UInt64(payload.count)
            let whole = watch.snapshotLeft == 0
            if whole {
                watch.cursor = watch.afterSnapshot
                watch.afterSnapshot = nil
            }
            watches[terminalID] = watch
            emitOutput(terminalID, payload)
            if whole { becameCurrent(terminalID) }
            return
        }
        guard var cursor = watch.cursor else { return }
        switch cursor.accept(header, payloadLength: payload.count) {
        case .applied:
            watch.cursor = cursor
            watches[terminalID] = watch
            emitOutput(terminalID, payload)
            if let to = watch.deltaTo, cursor.offset >= to { becameCurrent(terminalID) }
        case .duplicate, .wrongEpoch:
            break
        case .gap:
            subscribe(terminalID)
        }
    }

    private func received(_ message: BNHostMessage) {
        switch message.body {
        case .pong(let pong):
            unansweredPings = 0
            pongCount += 1
            if let probe = measuredPing, probe.nonce == pong.nonce {
                measuredPing = nil
                let elapsed = probe.sent.duration(to: .now)
                guard probe.pauses == hold.pauses, elapsed <= .seconds(timing.pingInterval) else {
                    publishRoundTrip(nil)
                    return
                }
                publishRoundTrip(Int(exactly: (elapsed / .milliseconds(1)).rounded(.down)))
            }
        case .commandResult(let result):
            if !message.unknownFields.data.isEmpty {
                switch result.result {
                case .workspaceActivity, .redisSlowLog:
                    commands.removeValue(forKey: result.commandID)?.waiter.resume(throwing: Self.otherKind)
                    return
                default: break
                }
            }
            commands.removeValue(forKey: result.commandID)?.waiter.resume(returning: result)
        case .resumeCurrent(let current):
            if let terminalID = terminal(for: current.handle) { becameCurrent(terminalID) }
            if let chatID = chat(for: current.handle) { chatBecameCurrent(chatID) }
        case .resumeDelta(let delta):
            guard let terminalID = terminal(for: delta.handle), let cursor = watches[terminalID]?.cursor else { return }
            if cursor.offset >= delta.to { becameCurrent(terminalID) } else { watches[terminalID]?.deltaTo = delta.to }
        case .resumeReset(let reset):
            switch reset.state {
            case .host(let host)?:
                guard UInt32(hostHandle ?? 0) == reset.handle else { return }
                hostSeq = SeqCursor(seq: host.seq)
                var update = message
                if connectionVersion != Limits.protocolVersion, host.snapshot.supportsCheckedServerCopy {
                    update.resumeReset.host.snapshot.supportsCheckedServerCopy = false
                }
                serverCopy = CheckedServerCopy.Source(update.resumeReset.host.snapshot)
                emit.yield(.host(update))
            case .terminal(let terminal)?:
                guard let terminalID = self.terminal(for: reset.handle) else { return }
                terminalReset(terminalID, epoch: reset.epoch, terminal)
            case .session(let session)?:
                // The host also sends this with no subscribe before, to a
                // subscriber that was too slow (CONTRACTS-3.md 11.2 rule 6).
                guard let chatID = chat(for: reset.handle) else { return }
                // The host replays the stored events up to `last_seq`: until
                // the last one, what the reader holds goes back in time.
                let replayEnd = session.chat.lastSeq
                let replays = session.seq < replayEnd
                if replays { chatBehind(chatID) }
                chats[chatID]?.epoch = reset.epoch
                chats[chatID]?.cursor = SeqCursor(seq: session.seq)
                chats[chatID]?.replayEnd = replays ? replayEnd : nil
                emitChat.yield(.reset(chatID: chatID, session))
                // With no replay, a chat that was current stays so: nothing more is told.
                if !replays { chatBecameCurrent(chatID) }
            case .git(let git)?:
                guard let workspaceID = UInt16(exactly: reset.handle).flatMap({ gitHandles[$0] }) else { return }
                emitGit.yield(.state(workspaceID: workspaceID, git.state))
            case .device(let device)?:
                guard let handle = deviceHandle, UInt32(handle) == reset.handle else { return }
                emitDevice.yield(.reset(pending: device.pending, hostOffset: hostOffset))
            case .phone(let phone)?:
                guard let handle = phoneHandle, UInt32(handle) == reset.handle else { return }
                emitPhone.yield(.reset(pending: phone.pending, hostOffset: hostOffset))
            case .talk(let talk)?:
                guard let handle = UInt16(exactly: reset.handle), let watch = talks[handle] else { return }
                watch.emit.yield(.reset(talk))
            case nil:
                break
            }
        case .hostEvent(let event):
            guard UInt32(hostHandle ?? 0) == event.handle, var cursor = hostSeq else { return }
            switch cursor.accept(event.seq) {
            case .applied:
                hostSeq = cursor
                serverCopy?.apply(event)
                emit.yield(.host(message))
            case .duplicate, .wrongEpoch:
                break
            case .gap:
                // An event is missing: a new subscribe gives a full snapshot.
                if let handle = hostHandle { sendUnsubscribe(handle) }
                subscribeHost()
            }
        case .sessionEvent(let message):
            // Before the first reset the app holds nothing that an event could change.
            guard let chatID = chat(for: message.handle), var watch = chats[chatID], watch.epoch != nil else { return }
            // A transient event has no number: it is passed on where it came.
            if message.event.seq == 0 {
                emitChat.yield(.event(chatID: chatID, message.event))
                return
            }
            switch watch.cursor.accept(message.event.seq) {
            case .applied:
                chats[chatID] = watch
                emitChat.yield(.event(chatID: chatID, message.event))
                if let end = watch.replayEnd, watch.cursor.seq >= end { chatBecameCurrent(chatID) }
            case .duplicate, .wrongEpoch:
                break
            case .gap:
                // An event is missing. The host sends it again from the position.
                subscribeChat(chatID)
            }
        case .gitEvent(let event):
            // The state is whole each time: a missing event changes nothing
            // that the next one does not say again.
            guard let workspaceID = UInt16(exactly: event.handle).flatMap({ gitHandles[$0] }) else { return }
            emitGit.yield(.state(workspaceID: workspaceID, event.state))
        case .deviceEvent(let event):
            // A handle that is not the current one is a stream that the tool turned off.
            guard let handle = deviceHandle, UInt32(handle) == event.handle else { return }
            emitDevice.yield(.event(event))
        case .phoneEvent(let event):
            guard let handle = phoneHandle, UInt32(handle) == event.handle else { return }
            emitPhone.yield(.event(event))
        case .talkEvent(let message):
            // A handle that is not a talk that runs is a talk that the phone stopped.
            guard let handle = UInt16(exactly: message.handle), let watch = talks[handle], let event = message.event else { return }
            if case .ended = event {
                endTalk(handle, with: .event(event))
            } else {
                watch.emit.yield(.event(event))
            }
        case .streamError(let error):
            if let handle = UInt16(exactly: error.handle), talks[handle] != nil {
                // A notice that does not end the stream is for input: a talk has none to fix.
                if error.ended { endTalk(handle, with: .failed(code: error.error.code, message: error.error.message)) }
                return
            }
            if let handle = deviceHandle, UInt32(handle) == error.handle {
                guard error.ended else { return }
                deviceHandle = nil
                Self.deviceLog.error("the host ended the device stream: \(error.error.message, privacy: .public)")
                emitDevice.yield(.ended(code: error.error.code, message: error.error.message))
                return
            }
            if let handle = phoneHandle, UInt32(handle) == error.handle {
                guard error.ended else { return }
                phoneHandle = nil
                Self.phoneLog.error("the host ended the phone stream: \(error.error.message, privacy: .public)")
                emitPhone.yield(.ended(code: error.error.code, message: error.error.message))
                return
            }
            if let handle = UInt16(exactly: error.handle), let workspaceID = gitHandles[handle] {
                guard error.ended else { return }
                gitHandles[handle] = nil
                gits[workspaceID] = nil
                emitGit.yield(.ended(workspaceID: workspaceID, code: error.error.code, message: error.error.message))
                return
            }
            if let chatID = chat(for: error.handle) {
                chatStreamError(chatID, error)
                return
            }
            guard let terminalID = terminal(for: error.handle) else { return }
            if !error.ended {
                if error.error.code == .staleEpoch {
                    emit.yield(.notice(terminalID: terminalID, text: "Your input was not sent: the terminal has a new process."))
                }
            } else if error.error.code == .notFound {
                // The terminal was closed, or it never was (CONTRACTS.md section 6.2).
                if let handle = watches[terminalID]?.handle { handles[handle] = nil }
                watches[terminalID] = nil
                emit.yield(.terminalClosed(terminalID: terminalID))
            } else {
                streamFailed(terminalID, error.error)
            }
        case .speedProbe(let probe):
            echo(probe)
        case .goodbye:
            closeTransport()
        case .welcome, .reject, nil:
            break
        // Part 7: frames of the handshake and of a pairing. After `welcome`
        // they mean nothing, on a token or a keyed connection (CONTRACTS-7.md 2.5).
        case .keyChallenge, .pairPending, .pairResult:
            break
        }
    }

    private func terminal(for handle: UInt32) -> String? {
        UInt16(exactly: handle).flatMap { handles[$0] }
    }

    private func chat(for handle: UInt32) -> String? {
        UInt16(exactly: handle).flatMap { chatHandles[$0] }
    }

    /// `stream_error` for the stream of a chat. A notice that does not end
    /// the stream is for input, and a chat has none: it is dropped.
    private func chatStreamError(_ chatID: String, _ error: BNStreamError) {
        guard error.ended else { return }
        if let handle = chats[chatID]?.handle { chatHandles[handle] = nil }
        chats[chatID]?.handle = nil
        if error.error.code == .notFound { chats[chatID] = nil } else { chatBehind(chatID) }
        // ponytail: a stream that the host ended with another error (it could
        // not read the journal) stays behind until the next connection. If
        // such faults pass by themselves, subscribe again one time, as a
        // terminal does.
        emitChat.yield(.streamFailed(chatID: chatID, code: error.error.code, message: error.error.message))
    }

    /// The host ended a terminal stream with an error that does not say that
    /// the terminal is gone: a fault of its sender (`INTERNAL`), or a
    /// subscribe that it refused (`INVALID_ARGUMENT`). The terminal stays
    /// watched, the app is told, and one new subscribe goes out.
    private func streamFailed(_ terminalID: String, _ error: BNError) {
        streamEnded(terminalID)
        emit.yield(.terminalStreamFailed(terminalID: terminalID, code: error.code, message: error.message))
        // ponytail: one new subscribe for each time that the stream was
        // current, so a host that fails every subscribe is not asked in a
        // loop. A stream that fails two times in a row stays behind until the
        // next connection. If hosts show faults that pass after a while, give
        // a stream the waits of `reconnectDelays`, as the connection has.
        guard watches[terminalID]?.subscribedAfterFailure == false else { return }
        watches[terminalID]?.subscribedAfterFailure = true
        let (current, wait) = (generation, timing.reconnectDelays.first ?? 0)
        Task {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            self.subscribeAfterFailure(terminalID, generation: current)
        }
    }

    /// Only on the connection of the failure, and only when the terminal is
    /// still watched and nothing subscribed it in the meantime.
    private func subscribeAfterFailure(_ terminalID: String, generation current: Int) {
        guard current == generation, state == .ready, let watch = watches[terminalID], watch.handle == nil else { return }
        subscribe(terminalID)
    }

    /// `resume_reset` for a terminal: the copy is dropped, and no position
    /// holds until every snapshot byte arrived (CONTRACTS.md section 6.3).
    private func terminalReset(_ terminalID: String, epoch: UInt32, _ terminal: BNTerminalReset) {
        guard var watch = watches[terminalID] else { return }
        if let visit = watch.visit, visit.epoch != epoch {
            removeTerminalWatch(terminalID)
            emit.yield(.terminalStreamFailed(terminalID: terminalID, code: .staleEpoch,
                                             message: "The terminal has a new process."))
            return
        }
        // Input that was typed for the old process never reaches the new one.
        // The last epoch that this client saw counts, not the cursor: a
        // snapshot that was cut leaves no cursor, and the keys are still old.
        if let old = watch.lastEpoch, old != epoch {
            let dropped = watch.input.dropAll()
            if dropped > 0 {
                emit.yield(.notice(terminalID: terminalID, text: "\(dropped == 1 ? "1 key was" : "\(dropped) keys were") not sent: the terminal has a new process."))
            }
        }
        watch.lastEpoch = epoch
        watch.cursor = nil
        watch.deltaTo = nil
        watch.afterSnapshot = TermCursor(epoch: epoch, offset: terminal.offset)
        watch.snapshotLeft = terminal.snapshotBytes
        watch.snapshotSeen = 0
        let empty = terminal.snapshotBytes == 0
        if empty {
            watch.cursor = watch.afterSnapshot
            watch.afterSnapshot = nil
        }
        watches[terminalID] = watch
        if !watch.catchingUp {
            watches[terminalID]?.catchingUp = true
            emit.yield(.terminalCatchingUp(terminalID: terminalID, true))
        }
        emit.yield(.terminalReset(terminalID: terminalID, cols: Int(terminal.cols), rows: Int(terminal.rows)))
        if empty { becameCurrent(terminalID) }
    }

    /// A clock in seconds that never goes back.
    private static func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }
}

/// The count of the terminal output that a connection read and that the
/// reader of its events did not take yet, and the place where the read loop
/// waits while that count is over `Limits.clientOutputHeldBytes`.
private final class OutputHold: Sendable {
    private struct State {
        var held = 0
        var pauses = 0
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func add(_ count: Int) {
        state.withLock { $0.held += count }
    }

    func taken(_ count: Int) {
        let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.held -= count
            guard state.held <= Limits.clientOutputHeldBytes else { return nil }
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume()
    }

    /// Returns at once while the count is at or under the limit. Above it,
    /// returns when the reader took enough, or at `release`. The read loop
    /// reads one frame between two calls, so the count is never more than
    /// the limit plus one frame.
    func untilUnderLimit() async {
        await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
            let wait = state.withLock { state -> Bool in
                guard state.held > Limits.clientOutputHeldBytes else { return false }
                state.pauses += 1
                state.waiter = waiter
                return true
            }
            if !wait { waiter.resume() }
        }
    }

    /// Lets a read loop that waits go on, whatever the count is: `stop`.
    func release() {
        state.withLock { state -> CheckedContinuation<Void, Never>? in
            defer { state.waiter = nil }
            return state.waiter
        }?.resume()
    }

    /// True while the read loop waits.
    var isPaused: Bool { state.withLock { $0.waiter != nil } }

    /// How many times the read loop had to wait. A ping timer compares two
    /// values: a read loop that waited in between cannot have seen the pong.
    var pauses: Int { state.withLock { $0.pauses } }
}

/// Hands the events to their one reader. When the reader asks for the next
/// event, it is done with the one before: its bytes are taken.
///
/// Unchecked: `events` has one reader, and only the task of that reader
/// comes here, one call after the other.
private final class EventTaker: @unchecked Sendable {
    private var iterator: AsyncStream<ConnectionEvent>.Iterator
    private let hold: OutputHold
    private var lastOutput = 0

    init(_ events: AsyncStream<ConnectionEvent>, hold: OutputHold) {
        iterator = events.makeAsyncIterator()
        self.hold = hold
    }

    func next() async -> ConnectionEvent? {
        if lastOutput > 0 {
            hold.taken(lastOutput)
            lastOutput = 0
        }
        let event = await iterator.next()
        if case .terminalOutput(_, let bytes) = event { lastOutput = bytes.count }
        return event
    }
}
