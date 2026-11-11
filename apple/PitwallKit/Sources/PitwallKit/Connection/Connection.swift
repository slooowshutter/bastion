import Foundation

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

/// The states of CONTRACTS.md section 4.4.
public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case handshaking
    case ready
    /// The host refused. No retry until the owner acts.
    case rejected(PWRejectCode)
}

/// What a connection tells the app.
public enum ConnectionEvent: Sendable {
    case state(ConnectionState)
    /// `welcome` arrived.
    case welcome(PWWelcome)
    /// The `host` stream: a reset or an event, in order and with no gap, for
    /// `HostStore.reduce`.
    case host(PWHostMessage)
    /// A terminal view must start again with this size (`resume_reset`).
    case terminalReset(terminalID: String, cols: Int, rows: Int)
    /// Bytes for a terminal view, in order: snapshot bytes, then output.
    case terminalOutput(terminalID: String, bytes: Data)
    /// A terminal stream is behind (`true`) or current (`false`).
    case terminalCatchingUp(terminalID: String, Bool)
    /// The host closed this terminal. Nothing more will come for it.
    case terminalClosed(terminalID: String)
    /// A notice for the person, for example dropped keys.
    case notice(terminalID: String?, text: String)
}

/// The times of a connection. The app uses `standard`. Tests use short ones.
public struct ConnectionTiming: Sendable {
    public var pingInterval: TimeInterval
    public var handshakeTimeout: TimeInterval
    public var probeTimeout: TimeInterval
    /// Waits before each new connection attempt. The last one repeats.
    public var reconnectDelays: [TimeInterval]

    public static let standard = ConnectionTiming(
        pingInterval: Limits.pingInterval, handshakeTimeout: Limits.handshakeTimeout, probeTimeout: Limits.probeTimeout,
        reconnectDelays: Limits.reconnectDelays)

    public init(pingInterval: TimeInterval, handshakeTimeout: TimeInterval, probeTimeout: TimeInterval, reconnectDelays: [TimeInterval]) {
        self.pingInterval = pingInterval
        self.handshakeTimeout = handshakeTimeout
        self.probeTimeout = probeTimeout
        self.reconnectDelays = reconnectDelays
    }
}

public enum ConnectionError: Error, Equatable {
    /// `stop` was called, or the host refused this client, before the result came.
    case stopped
    case handshakeTimeout
    /// The first frame of the host was not `welcome` or `reject`.
    case badHandshake
}

/// One connection to one host. It connects again by itself.
public actor Connection {
    /// What the connection knows about one terminal that the app watches.
    private struct Watch {
        /// `nil`: the app holds no copy, or a snapshot is on its way.
        var cursor: TermCursor?
        /// The handle of this connection. `nil` while not connected.
        var handle: UInt16?
        var catchingUp = true
        /// After `resume_delta`: current when the cursor reaches this offset.
        var deltaTo: UInt64?
        /// After `resume_reset`: the position that holds once all snapshot bytes arrived.
        var afterSnapshot: TermCursor?
        var snapshotLeft: UInt64 = 0
        var snapshotSeen: UInt64 = 0
        var input = InputQueue()
    }

    private struct PendingCommand {
        var body: PWCommand.OneOf_Body
        var waiter: CheckedContinuation<PWCommandResult, any Error>
    }

    private let dialer: any TransportDialer
    private let credentials: Credentials
    private let timing: ConnectionTiming
    /// Random for each start of the app, for the host log.
    private let sessionID = PitwallID.make()

    /// Everything that happens, in order. One reader.
    public nonisolated let events: AsyncStream<ConnectionEvent>
    private let emit: AsyncStream<ConnectionEvent>.Continuation

    private var state: ConnectionState = .disconnected
    private var runner: Task<Void, Never>?
    private var transport: (any Transport)?
    /// Frames leave through one queue, so their order is the order of the calls.
    private var outbox: AsyncStream<Data>.Continuation?
    private var writer: Task<Void, Never>?
    private var pinger: Task<Void, Never>?
    /// Grows at each connection. A timer of an old connection sees that it is old.
    private var generation = 0

    /// A handle is used one time in a connection (CONTRACTS.md section 6.2).
    private var nextHandle: UInt16 = 1
    private var handles: [UInt16: String] = [:]
    private var watches: [String: Watch] = [:]
    private var hostHandle: UInt16?
    private var hostSeq: SeqCursor?
    private var commands: [String: PendingCommand] = [:]
    private var unansweredPings = 0
    private var pongCount = 0

    public init(dialer: any TransportDialer, credentials: Credentials, timing: ConnectionTiming = .standard) {
        self.dialer = dialer
        self.credentials = credentials
        self.timing = timing
        (events, emit) = AsyncStream<ConnectionEvent>.makeStream()
    }

    // MARK: - What the app calls

    /// Starts to connect, and keeps the connection up until `stop`. After a
    /// `rejected` state, it tries again.
    public func start() {
        guard runner == nil else { return }
        runner = Task { await self.run() }
    }

    public func stop() async {
        runner?.cancel()
        runner = nil
        await tearDown()
        set(.disconnected)
        failCommands()
    }

    /// The wake probe of CONTRACTS.md section 4.3: one ping now. With no pong
    /// in `probeTimeout`, the socket is taken for dead.
    public func probe() {
        guard state == .ready else { return }
        let (current, seen) = (generation, pongCount)
        sendPing()
        let wait = timing.probeTimeout
        Task {
            try? await Task.sleep(for: .seconds(wait))
            await self.dropIfSilent(generation: current, pongsBefore: seen)
        }
    }

    /// Sends a command and waits for its result. It keeps the command ID
    /// over a reconnect, so the host runs it one time.
    public func run(_ command: PWCommand.OneOf_Body) async throws -> PWCommandResult {
        let id = PitwallID.make()
        return try await withCheckedThrowingContinuation { waiter in
            commands[id] = PendingCommand(body: command, waiter: waiter)
            if state == .ready { sendCommand(id) }
        }
    }

    /// Follows the output of a terminal, and resumes it after each reconnect.
    public func watchTerminal(_ terminalID: String) {
        guard watches[terminalID] == nil else { return }
        watches[terminalID] = Watch()
        if state == .ready { subscribe(terminalID) }
    }

    public func unwatchTerminal(_ terminalID: String) {
        guard let watch = watches.removeValue(forKey: terminalID) else { return }
        if let handle = watch.handle {
            handles[handle] = nil
            var message = PWClientMessage()
            message.unsubscribe.handle = UInt32(handle)
            send(message)
        }
    }

    /// Input for a terminal, under the rules of CONTRACTS.md section 12.
    public func sendInput(_ bytes: Data, to terminalID: String) {
        guard watches[terminalID] != nil else { return }
        watches[terminalID]?.input.enqueue(bytes, now: Self.now())
        flushInput(terminalID)
    }

    // MARK: - The life of one connection

    private func run() async {
        var attempt = 0
        while !Task.isCancelled {
            let delay = timing.reconnectDelays.isEmpty ? 0 : timing.reconnectDelays[min(attempt, timing.reconnectDelays.count - 1)]
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if Task.isCancelled { return }
            attempt += 1
            set(.connecting)
            do {
                let transport = try await dialer.dial()
                if Task.isCancelled {
                    await transport.close()
                    return
                }
                self.transport = transport
                set(.handshaking)
                let welcome = try await handshake(on: transport)
                attempt = 0
                becomeReady(on: transport, welcome: welcome)
                while let frame = try await transport.receive() {
                    handle(frame)
                }
            } catch let refusal as Refused {
                await tearDown()
                set(.rejected(refusal.code))
                failCommands()
                runner = nil
                return
            } catch {
                // A dead socket, a bad frame, a timeout: all end here, and the loop connects again.
            }
            await tearDown()
            if Task.isCancelled { return }
            set(.disconnected)
        }
    }

    private struct Refused: Error {
        var code: PWRejectCode
    }

    private func handshake(on transport: any Transport) async throws -> PWWelcome {
        var message = PWClientMessage()
        message.hello.protocol = Limits.protocolVersion
        message.hello.build = credentials.build
        message.hello.deviceID = credentials.deviceID
        message.hello.token = credentials.token
        message.hello.sessionID = sessionID
        try await transport.send(try FrameCodec.encode(message))

        let timeout = timing.handshakeTimeout
        let first: Data? = try await withThrowingTaskGroup(of: Data?.self) { group in
            group.addTask { try await transport.receive() }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                // A receive that waits does not end when its task is cancelled. Closing the transport ends it.
                await transport.close()
                throw ConnectionError.handshakeTimeout
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        guard let first, case .message(let answer) = try FrameCodec.decodeFromHost(first) else { throw ConnectionError.badHandshake }
        switch answer.body {
        case .welcome(let welcome): return welcome
        case .reject(let reject): throw Refused(code: reject.code)
        default: throw ConnectionError.badHandshake
        }
    }

    private func becomeReady(on transport: any Transport, welcome: PWWelcome) {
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

        set(.ready)
        emit.yield(.welcome(welcome))
        subscribeHost()
        for terminalID in watches.keys.sorted() { subscribe(terminalID) }
        for id in commands.keys.sorted() { sendCommand(id) }
    }

    /// The end of a connection: every stream is behind until its next resume answer.
    private func tearDown() async {
        pinger?.cancel()
        pinger = nil
        outbox?.finish()
        outbox = nil
        writer?.cancel()
        writer = nil
        if let transport {
            self.transport = nil
            await transport.close()
        }
        handles.removeAll()
        hostHandle = nil
        hostSeq = nil
        for terminalID in watches.keys.sorted() {
            watches[terminalID]?.handle = nil
            watches[terminalID]?.deltaTo = nil
            // A snapshot that did not arrive whole is no copy at all.
            if watches[terminalID]?.afterSnapshot != nil {
                watches[terminalID]?.afterSnapshot = nil
                watches[terminalID]?.snapshotLeft = 0
                watches[terminalID]?.cursor = nil
            }
            if watches[terminalID]?.catchingUp == false {
                watches[terminalID]?.catchingUp = true
                emit.yield(.terminalCatchingUp(terminalID: terminalID, true))
            }
        }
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

    private func send(_ message: PWClientMessage) {
        if let frame = try? FrameCodec.encode(message) { send(frame) }
    }

    private func takeHandle() -> UInt16? {
        // 65,535 subscriptions in one connection: start a new connection for more.
        guard nextHandle < UInt16.max else {
            Task { await self.transport?.close() }
            return nil
        }
        defer { nextHandle += 1 }
        return nextHandle
    }

    private func subscribeHost() {
        guard let handle = takeHandle() else { return }
        hostHandle = handle
        hostSeq = nil
        var message = PWClientMessage()
        message.subscribe.handle = UInt32(handle)
        message.subscribe.stream = StreamName.host.name
        send(message)
    }

    private func subscribe(_ terminalID: String) {
        guard var watch = watches[terminalID], let handle = takeHandle() else { return }
        if let old = watch.handle { handles[old] = nil }
        watch.handle = handle
        watch.deltaTo = nil
        watch.afterSnapshot = nil
        watch.snapshotLeft = 0
        handles[handle] = terminalID
        var message = PWClientMessage()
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

    private func sendCommand(_ id: String) {
        guard let pending = commands[id] else { return }
        var message = PWClientMessage()
        message.command.commandID = id
        message.command.body = pending.body
        send(message)
    }

    private func sendPing() {
        var message = PWClientMessage()
        message.ping.nonce = UInt64.random(in: 1...UInt64.max)
        send(message)
    }

    /// Two pings in a row with no pong: the socket is dead (CONTRACTS.md section 4.3).
    private func pingTick(generation current: Int) {
        guard current == generation, state == .ready else { return }
        if unansweredPings >= 2 {
            Task { await self.transport?.close() }
            return
        }
        unansweredPings += 1
        sendPing()
    }

    private func dropIfSilent(generation current: Int, pongsBefore: Int) async {
        guard current == generation, state == .ready, pongCount == pongsBefore else { return }
        await transport?.close()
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
        emit.yield(.terminalCatchingUp(terminalID: terminalID, false))
        flushInput(terminalID)
    }

    // MARK: - Receiving

    private func handle(_ frame: Data) {
        guard let decoded = try? FrameCodec.decodeFromHost(frame) else {
            // A frame that does not decode: this host and this client do not match. Start again.
            Task { await self.transport?.close() }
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
            emit.yield(.terminalOutput(terminalID: terminalID, bytes: Data(payload)))
            if whole { becameCurrent(terminalID) }
            return
        }
        guard var cursor = watch.cursor else { return }
        switch cursor.accept(header, payloadLength: payload.count) {
        case .applied:
            watch.cursor = cursor
            watches[terminalID] = watch
            emit.yield(.terminalOutput(terminalID: terminalID, bytes: Data(payload)))
            if let to = watch.deltaTo, cursor.offset >= to { becameCurrent(terminalID) }
        case .duplicate, .wrongEpoch:
            break
        case .gap:
            subscribe(terminalID)
        }
    }

    private func received(_ message: PWHostMessage) {
        switch message.body {
        case .pong:
            unansweredPings = 0
            pongCount += 1
        case .commandResult(let result):
            commands.removeValue(forKey: result.commandID)?.waiter.resume(returning: result)
        case .resumeCurrent(let current):
            if let terminalID = terminal(for: current.handle) { becameCurrent(terminalID) }
        case .resumeDelta(let delta):
            guard let terminalID = terminal(for: delta.handle), let cursor = watches[terminalID]?.cursor else { return }
            if cursor.offset >= delta.to { becameCurrent(terminalID) } else { watches[terminalID]?.deltaTo = delta.to }
        case .resumeReset(let reset):
            switch reset.state {
            case .host(let host)?:
                guard UInt32(hostHandle ?? 0) == reset.handle else { return }
                hostSeq = SeqCursor(seq: host.seq)
                emit.yield(.host(message))
            case .terminal(let terminal)?:
                guard let terminalID = self.terminal(for: reset.handle) else { return }
                terminalReset(terminalID, epoch: reset.epoch, terminal)
            case nil:
                break
            }
        case .hostEvent(let event):
            guard UInt32(hostHandle ?? 0) == event.handle, var cursor = hostSeq else { return }
            switch cursor.accept(event.seq) {
            case .applied:
                hostSeq = cursor
                emit.yield(.host(message))
            case .duplicate, .wrongEpoch:
                break
            case .gap:
                // An event is missing: a new subscribe gives a full snapshot.
                if let handle = hostHandle {
                    var unsubscribe = PWClientMessage()
                    unsubscribe.unsubscribe.handle = UInt32(handle)
                    send(unsubscribe)
                }
                subscribeHost()
            }
        case .streamError(let error):
            guard let terminalID = terminal(for: error.handle) else { return }
            if error.ended {
                if let handle = watches[terminalID]?.handle { handles[handle] = nil }
                watches[terminalID] = nil
                emit.yield(.terminalClosed(terminalID: terminalID))
            } else if error.error.code == .staleEpoch {
                emit.yield(.notice(terminalID: terminalID, text: "Your input was not sent: the terminal has a new process."))
            }
        case .goodbye:
            Task { await self.transport?.close() }
        case .welcome, .reject, nil:
            break
        }
    }

    private func terminal(for handle: UInt32) -> String? {
        UInt16(exactly: handle).flatMap { handles[$0] }
    }

    /// `resume_reset` for a terminal: the copy is dropped, and no position
    /// holds until every snapshot byte arrived (CONTRACTS.md section 6.3).
    private func terminalReset(_ terminalID: String, epoch: UInt32, _ terminal: PWTerminalReset) {
        guard var watch = watches[terminalID] else { return }
        // Input that was typed for the old process never reaches the new one.
        if let old = watch.cursor?.epoch, old != epoch {
            let dropped = watch.input.dropAll()
            if dropped > 0 {
                emit.yield(.notice(terminalID: terminalID, text: "\(dropped == 1 ? "1 key was" : "\(dropped) keys were") not sent: the terminal has a new process."))
            }
        }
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
