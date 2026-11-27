import Foundation
import Testing

@testable import PitwallKit

// Test P3.10 of the lead (IMPLEMENTATION.md section 12; CONTRACTS-3.md 11.2;
// CONTRACTS.md section 6). A client whose connection is cut 1,000 times at
// random moments while a chat streams ends with the same chat as a client
// that was never cut.
//
// It runs a real Local engine, as `A17EngineTests` does. The agent is the
// replay agent of `tests/claude-stream` in `--loop` mode with the fixture
// `allow`: each turn streams the input of a tool call in six deltas, asks
// for an approval, and streams a text. A filter makes the replay more like
// a real agent in two ways: a short wait after each frame, so a turn lasts
// long enough for a client to come back in its middle, and new IDs for
// each turn.
//
// A failure prints its seed. `P310_SEED=<seed> swift test --filter p310_`
// makes the same cuts again.

// MARK: - The random numbers

/// SplitMix64: the same numbers for the same seed, on every machine.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - The proxy that cuts

private struct ProxyFailed: Error {
    var what: String
}

/// A Unix socket of the given kind of address, for `bind` and `connect`.
private func withAddress(_ path: String, _ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws -> Int32 {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw ProxyFailed(what: "the path \(path) is too long for a socket") }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    return withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
}

/// A write to a socket whose other end is gone gives an error, not a signal.
private func noSignal(_ fd: Int32) {
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
}

/// What the proxy counted.
private struct ProxyCounts: Sendable {
    var connections = 0
    /// Connections that the proxy closed by its plan.
    var cuts = 0
    /// Cuts before the whole `welcome` reached the client.
    var inHandshake = 0
    /// Cuts with a part of a frame on its way to the client.
    var insideFrame = 0
    /// Cuts after an event of the chat reached the client on that connection.
    var inStream = 0
    /// Cuts by the byte count of the plan. The others came by its time.
    var byBytes = 0
    /// Whole frames that reached the socket of the client, by their kind.
    var resumeCurrent = 0
    var resets: [PWResetReason: Int] = [:]
    var sessionEvents = 0
}

/// Listens on a Unix socket and passes the bytes of each connection on to
/// the socket of the engine, both ways. It closes each connection at a
/// moment that a seeded generator chose: after a count of bytes in one
/// direction (often in the middle of a frame), or after a time. After
/// `total` cuts it only passes bytes on.
///
/// Unchecked: one lock guards every field that changes.
private final class CutProxy: @unchecked Sendable {
    /// When one connection is cut. The first limit that is reached counts.
    private struct Plan {
        var upBytes: Int?
        var downBytes: Int?
        var milliseconds: Int
    }

    /// One connection of the client, and its connection to the engine.
    ///
    /// Unchecked: the lock of the link guards `over` and the two sockets.
    private final class Link: @unchecked Sendable {
        let client: Int32
        let engine: Int32
        private let lock = NSLock()
        private var over = false
        private var closed = false
        private var pumpsLeft = 2

        init(client: Int32, engine: Int32) {
            self.client = client
            self.engine = engine
        }

        /// Ends both directions. True for the first call only.
        func end() -> Bool {
            lock.withLock {
                guard !over else { return false }
                over = true
                // A pump that waits in `read` returns. The sockets stay open
                // until both pumps are done, so no number is used again early.
                if !closed {
                    shutdown(client, SHUT_RDWR)
                    shutdown(engine, SHUT_RDWR)
                }
                return true
            }
        }

        func pumpDone() {
            lock.withLock {
                pumpsLeft -= 1
                guard pumpsLeft == 0 else { return }
                closed = true
                close(client)
                close(engine)
            }
        }
    }

    let path: String
    let total: Int
    private let enginePath: String
    private let listener: Int32
    private let lock = NSLock()
    private var random: SeededRandom
    private var counted = ProxyCounts()
    private var held = false
    private var stopped = false
    private var links: [ObjectIdentifier: Link] = [:]

    init(path: String, engine: String, seed: UInt64, cuts: Int) throws {
        self.path = path
        enginePath = engine
        total = cuts
        random = SeededRandom(state: seed)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw ProxyFailed(what: "socket: errno \(errno)") }
        guard try withAddress(path, { bind(listener, $0, $1) }) == 0 else { throw ProxyFailed(what: "bind \(path): errno \(errno)") }
        guard listen(listener, 16) == 0 else { throw ProxyFailed(what: "listen: errno \(errno)") }
        Thread.detachNewThread { [self] in accept() }
    }

    var counts: ProxyCounts { lock.withLock { counted } }

    /// An outage: the proxy takes no connection, and closes the one it has.
    /// A client that dials waits. `release` ends it.
    func hold() {
        let open = lock.withLock {
            held = true
            return Array(links.values)
        }
        for link in open { _ = link.end() }
    }

    func release() {
        lock.withLock { held = false }
    }

    func stop() {
        let open = lock.withLock {
            stopped = true
            return Array(links.values)
        }
        // The thread that waits in `accept` returns.
        shutdown(listener, SHUT_RDWR)
        close(listener)
        for link in open { _ = link.end() }
        unlink(path)
    }

    private func accept() {
        while true {
            while lock.withLock({ held && !stopped }) { usleep(2_000) }
            let client = Darwin.accept(listener, nil, nil)
            guard client >= 0 else { return }
            let engine = socket(AF_UNIX, SOCK_STREAM, 0)
            guard engine >= 0, (try? withAddress(enginePath, { connect(engine, $0, $1) })) == 0 else {
                close(client)
                if engine >= 0 { close(engine) }
                if lock.withLock({ stopped }) { return }
                continue
            }
            noSignal(client)
            noSignal(engine)
            serve(Link(client: client, engine: engine))
        }
    }

    /// The plan of the next connection. `nil` when all cuts are made.
    private func nextPlan() -> Plan? {
        lock.withLock {
            counted.connections += 1
            guard counted.cuts < total else { return nil }
            var plan = Plan(milliseconds: Int.random(in: 4...90, using: &random))
            switch Int.random(in: 0..<100, using: &random) {
            case 0..<8:
                // Inside `hello`, or inside the subscribes that follow it.
                plan.upBytes = Int.random(in: 0..<160, using: &random)
            case 8..<15:
                // Inside `welcome`, which is a record of about 120 bytes.
                plan.downBytes = Int.random(in: 0..<120, using: &random)
            default:
                // Anywhere after it: in the answers to the subscribes (about
                // 500 bytes), or many events later (a turn is a few thousand).
                let most = 1 << Int.random(in: 7...16, using: &random)
                plan.downBytes = 120 + Int.random(in: 0..<most, using: &random)
            }
            return plan
        }
    }

    private func serve(_ link: Link) {
        let plan = nextPlan()
        let id = ObjectIdentifier(link)
        let alive = lock.withLock {
            guard !stopped, !held else { return false }
            links[id] = link
            return true
        }
        if !alive { _ = link.end() }
        /// What reached the client so far, for the counts of a cut.
        let down = DownStream()

        // The cut of the plan. Only the first end of a link counts: a
        // connection that the client or the engine closed is no cut.
        let cut: @Sendable (_ byBytes: Bool) -> Void = { [self] byBytes in
            lock.withLock {
                guard counted.cuts < total, link.end() else { return }
                counted.cuts += 1
                if byBytes { counted.byBytes += 1 }
                let (frames, partial, events) = down.position
                if frames == 0 { counted.inHandshake += 1 }
                if partial { counted.insideFrame += 1 }
                if events > 0 { counted.inStream += 1 }
            }
        }
        if let plan {
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(plan.milliseconds)) { cut(false) }
        }
        Thread.detachNewThread { [self] in
            pump(from: link.client, to: link.engine, limit: plan?.upBytes, passed: { _ in }, cut: cut)
            _ = link.end()
            link.pumpDone()
        }
        Thread.detachNewThread { [self] in
            pump(from: link.engine, to: link.client, limit: plan?.downBytes, passed: { [self] bytes in took(down.add(bytes)) }, cut: cut)
            _ = link.end()
            link.pumpDone()
            lock.withLock { links[id] = nil }
        }
    }

    /// Copies bytes until one side ends, or until `limit` bytes passed.
    private func pump(from: Int32, to: Int32, limit: Int?, passed: (Data) -> Void, cut: (Bool) -> Void) {
        var left = limit
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        if left == 0 {
            cut(true)
            return
        }
        while true {
            let count = buffer.withUnsafeMutableBytes { read(from, $0.baseAddress, $0.count) }
            guard count > 0 else { return }
            let send = min(count, left ?? count)
            var sent = 0
            while sent < send {
                let wrote = buffer.withUnsafeBytes { write(to, $0.baseAddress.map { $0 + sent }, send - sent) }
                guard wrote > 0 else { return }
                sent += wrote
            }
            passed(Data(buffer[0..<send]))
            if let remaining = left {
                left = remaining - send
                if left == 0 {
                    cut(true)
                    return
                }
            }
        }
    }

    /// Counts the whole messages that reached the socket of the client.
    private func took(_ messages: [PWHostMessage]) {
        lock.withLock {
            for message in messages {
                switch message.body {
                case .resumeCurrent: counted.resumeCurrent += 1
                case .resumeReset(let reset):
                    if case .session? = reset.state { counted.resets[reset.reason, default: 0] += 1 }
                case .sessionEvent: counted.sessionEvents += 1
                default: break
                }
            }
        }
    }

    /// The bytes that went to the client on one connection, cut into frames.
    ///
    /// Unchecked: a lock guards every field.
    private final class DownStream: @unchecked Sendable {
        private let lock = NSLock()
        private var decoder = RecordDecoder()
        private var bytes = 0
        private var whole = 0
        private var frames = 0
        private var events = 0

        /// Returns the messages that these bytes completed.
        func add(_ chunk: Data) -> [PWHostMessage] {
            lock.withLock {
                bytes += chunk.count
                decoder.append(chunk)
                var done: [PWHostMessage] = []
                while let frame = try? decoder.next() {
                    whole += 4 + frame.count
                    frames += 1
                    guard case .message(let message)? = try? FrameCodec.decodeFromHost(frame) else { continue }
                    if case .sessionEvent? = message.body { events += 1 }
                    done.append(message)
                }
                return done
            }
        }

        /// The count of whole frames, true when a part of one more went
        /// out, and the count of events of the chat among the whole ones.
        var position: (frames: Int, partial: Bool, events: Int) {
            lock.withLock { (frames, bytes > whole, events) }
        }
    }
}

// MARK: - The engine and its clients

/// The test recorded an issue and does not go on.
private struct Stopped: Error {}

/// Waits until `done`, at most `seconds`. The clients work on the main
/// actor while this sleeps.
@MainActor
private func eventually(_ what: String, seconds: Double = 30, _ done: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !(await done()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in \(seconds) seconds: \(what)")
            throw Stopped()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// Runs `body` on a thread of GCD and waits there, never on the main thread:
/// a child process that is slow on a loaded Mac would hold every main-actor
/// test of the run (a406's timer of 300 ms waited 3 s behind one).
private func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global().async { continuation.resume(with: Result(catching: body)) }
    }
}

/// One device with its own connection, and the chat that it watches.
@MainActor
private final class Client {
    let connection: Connection
    var work = WorkState()
    var states: [ConnectionState] = []
    private(set) var chat: ChatModel?
    /// How many resets the stream of the chat got.
    private(set) var resets = 0
    /// The stored events that came, and the ends of turns among them.
    private(set) var stored = 0
    private(set) var turnsEnded = 0
    /// The number that the next stored event must have. `nil` before the first reset.
    private var next: UInt64?
    /// Every stored event that did not come one time and in order, and every stream that failed.
    private(set) var faults: [String] = []
    /// The longest text that each item showed while it streamed: the text
    /// of an answer or of the reasoning, and the input of a tool call.
    private(set) var streamed: [String: String] = [:]
    /// How many times an item that streams showed text that the events
    /// before had not shown: the proof that deltas reached the rows.
    private(set) var grew = 0
    /// How many times the start of an item came again while the item
    /// streamed: the host sends it, with the text so far, to a subscriber
    /// that comes in the middle of the item (CONTRACTS-3.md 11.2 rule 5).
    private(set) var startedAgain = 0
    private var started: Set<String> = []
    private var readers: [Task<Void, Never>] = []

    init(socket: String, credentials: Credentials) {
        // No wait before a new attempt: a cut is followed by a dial at once.
        connection = Connection(
            dialer: LocalSocketDialer(path: socket), credentials: credentials,
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 10, probeTimeout: 2, reconnectDelays: [0]))
        let connection = connection
        readers = [
            Task { [weak self] in
                for await event in connection.events { self?.took(event) }
            },
            Task { [weak self] in
                for await event in connection.chatEvents { self?.took(event) }
            },
        ]
    }

    private func took(_ event: ConnectionEvent) {
        switch event {
        case .state(let state): states.append(state)
        case .host(let message):
            WorkStore.reduce(&work, message)
            chat?.receive(message)
        default: break
        }
    }

    private func took(_ event: ChatEvent) {
        switch event {
        case .reset(_, let reset):
            resets += 1
            next = reset.seq + 1
        case .event(_, let event) where event.seq > 0:
            // CONTRACTS-3.md 11.2 rule 4: in order, with no gap, and one time.
            if event.seq != next, faults.count < 20 {
                faults.append("stored event \(event.seq) came where \(next.map(String.init) ?? "a reset") was due")
            }
            next = event.seq + 1
            stored += 1
            if case .turnCompleted? = event.body { turnsEnded += 1 }
        case .event(_, let event):
            if case .itemStarted? = event.body, !started.insert(event.itemID).inserted { startedAgain += 1 }
        case .streamFailed(_, let code, let message): faults.append("the stream failed: \(code) \(message)")
        case .catchingUp: break
        }
        chat?.receive(event)
        // The rows that stream are the newest ones.
        for entry in (chat?.state.entries ?? []).suffix(8) where entry.isStreaming {
            guard case .item(let item) = entry.body else { continue }
            let (text, held) = (item.text + item.inputJson, streamed[entry.id] ?? "")
            guard text.count > held.count else { continue }
            // CONTRACTS-3.md 5.5: a delta goes to the end of what is held, one time.
            if !text.hasPrefix(held), faults.count < 20 {
                faults.append("the item \(entry.id) showed \(held.debugDescription) and then \(text.debugDescription)")
            }
            streamed[entry.id] = text
            grew += 1
        }
    }

    /// Watches a chat from now on. It does not wait for the first reset.
    func watch(_ chatID: String) async -> ChatModel {
        let chat = ChatModel(chatID: chatID, connection: connection)
        self.chat = chat
        await connection.watchChat(chatID)
        return chat
    }

    func stop() async {
        await connection.stop()
        for reader in readers { reader.cancel() }
    }
}

/// A Local engine on its own root, with one project of a plain folder (no
/// git, so a turn makes no checkpoint).
@MainActor
private final class Rig {
    let top: URL
    private let root: URL
    private let tool: URL
    private let engine = Process()
    /// The engine ends in the planned way when this closes (`--with-parent`).
    private let parent = Pipe()
    private var clients: [Client] = []

    var socket: String { root.appendingPathComponent("state/pitwalld.sock").path }
    /// The log that the engine writes. A run that fails keeps it (`stop`).
    private var log: URL { root.appendingPathComponent("state/pitwalld.log") }

    init() async throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        tool = bin.appendingPathComponent("pitwall")
        let daemon = bin.appendingPathComponent("pitwalld")
        for program in [tool, daemon] {
            try #require(
                FileManager.default.isExecutableFile(atPath: program.path),
                "\(program.path) is missing. Run `cargo build -p pitwall-cli` in engine/ first")
        }
        // The real path: /tmp is a link. A short one: the path of a Unix socket is at most 103 bytes.
        top = URL(fileURLWithPath: "/private/tmp/pw-p310-\(UUID().uuidString.prefix(8).lowercased())")
        root = top.appendingPathComponent("e")
        let folder = top.appendingPathComponent("home/plain")
        for made in [root.appendingPathComponent("state"), folder] {
            try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        }
        try Data("plain\n".utf8).write(to: folder.appendingPathComponent("notes.txt"))

        // The stand-in for `claude`: the replay agent, and a filter on what
        // it prints. The replay agent prints a whole turn at once, and every
        // turn has the IDs of the recording. The filter waits after each
        // frame, so an item streams for a while. In each turn after the
        // first it gives the messages, the tool call and the approval
        // request their own IDs, as a real agent does.
        let filter = top.appendingPathComponent("pace.py")
        let script = """
            import sys, time
            turn = 0
            for line in sys.stdin:
                if turn:
                    line = line.replace('"msg_', '"msg_t%d_' % turn).replace('"toolu_', '"toolu_t%d_' % turn)
                    if '"subtype":"can_use_tool"' in line:
                        line = line.replace('"request_id":"', '"request_id":"t%d-' % turn)
                sys.stdout.write(line)
                sys.stdout.flush()
                if '"type":"result"' in line:
                    turn += 1
                time.sleep(0.002)

            """
        try Data(script.utf8).write(to: filter)
        let claude = top.appendingPathComponent("claude")
        let replay = repoRoot.appendingPathComponent("tests/claude-stream/replay_agent.py").path
        try Data("#!/bin/sh\npython3 '\(replay)' --fixture allow --loop \"$@\" | python3 '\(filter.path)'\n".utf8).write(to: claude)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        let settings = try JSONSerialization.data(withJSONObject: ["claude_path": claude.path])
        try settings.write(to: root.appendingPathComponent("state/settings.json"))

        engine.executableURL = daemon
        engine.arguments = ["--role", "local", "--with-parent", "--name", "P3.10 test", "--root", root.path]
        engine.environment = environment
        engine.standardInput = parent
        engine.standardOutput = FileHandle.nullDevice
        engine.standardError = FileHandle.nullDevice
        try engine.run()
        do {
            try await eventually("the engine answers on its socket") { (try? await self.run(["term", "list"]))?.status == 0 }
            let opened = try await run(["project", "open", folder.path])
            try #require(opened.status == 0, "project open: \(opened.output)")
        } catch {
            await stop()
            throw error
        }
    }

    /// The home folder of the engine and of the tool is the one of the test.
    private var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = top.appendingPathComponent("home").path
        environment["SHELL"] = "/bin/sh"
        return environment
    }

    /// Runs `pitwall --root <root>` with these arguments to its end.
    private func run(_ arguments: [String]) async throws -> (status: Int32, output: String) {
        let (tool, arguments, environment) = (tool, ["--root", root.path] + arguments, environment)
        return try await offMain {
            let process = Process()
            process.executableURL = tool
            process.arguments = arguments
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            process.waitUntilExit()
            return (process.terminationStatus, text)
        }
    }

    /// A new device with its own token, on `socket`. Its connection is started.
    func client(on socket: String) async throws -> Client {
        let deviceID = PitwallID.make()
        let made = try await run(["token", "new", "P3.10 device", "--device", deviceID])
        // The second line of `pitwall token new`: "token <token>".
        let token = made.output.split(separator: "\n").dropFirst().first.flatMap { $0.hasPrefix("token ") ? String($0.dropFirst(6)) : nil }
        let client = Client(
            socket: socket,
            credentials: Credentials(deviceID: deviceID, token: try #require(token, "token new failed with status \(made.status)"), build: try await engineBuild()))
        clients.append(client)
        await client.connection.start()
        return client
    }

    /// What `pitwalld --build` prints: a host takes only a client of its build.
    private func engineBuild() async throws -> String {
        let daemon = engine.executableURL
        return try await offMain {
            let process = Process()
            process.executableURL = daemon
            process.arguments = ["--build"]
            let output = Pipe()
            process.standardOutput = output
            try process.run()
            let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            process.waitUntilExit()
            return text.trimmingCharacters(in: .newlines)
        }
    }

    /// `keepLogAs`: the log of the engine is moved there before the folder
    /// of the test goes, for a run that failed.
    func stop(keepLogAs kept: URL? = nil) async {
        for client in clients { await client.stop() }
        try? parent.fileHandleForWriting.close()
        // The planned stop ends the agent processes. An engine that does not end is killed.
        try? await eventually("the engine ended", seconds: 15) { !self.engine.isRunning }
        if engine.isRunning { kill(engine.processIdentifier, SIGKILL) }
        if let kept {
            try? FileManager.default.removeItem(at: kept)
            do {
                try FileManager.default.moveItem(at: log, to: kept)
                print("p310: the log of the engine of this run is \(kept.path)")
            } catch {
                print("p310: the log of the engine could not be kept: \(error)")
            }
        }
        try? FileManager.default.removeItem(at: top)
    }
}

// MARK: - The comparison

/// The first field in which two clients do not hold the same chat, in
/// words. `nil`: they hold the same chat.
private func firstDifference(_ a: ChatState, _ b: ChatState) -> String? {
    for (index, (rowA, rowB)) in zip(a.entries, b.entries).enumerated() where rowA != rowB {
        return "row \(index) of \(a.entries.count) and \(b.entries.count).\nA: \(rowA)\nB: \(rowB)"
    }
    if a.entries.count != b.entries.count {
        let (longer, name) = a.entries.count > b.entries.count ? (a.entries, "A") : (b.entries, "B")
        let extra = longer[min(a.entries.count, b.entries.count)]
        return "A has \(a.entries.count) rows and B has \(b.entries.count). The first row that only \(name) has: \(extra)"
    }
    if a.queue != b.queue { return "the queue.\nA: \(a.queue)\nB: \(b.queue)" }
    if a.approvals != b.approvals { return "the approvals.\nA: \(a.approvals)\nB: \(b.approvals)" }
    if a.lastSeq != b.lastSeq { return "lastSeq. A: \(a.lastSeq) B: \(b.lastSeq)" }
    if a.oldestSeq != b.oldestSeq { return "oldestSeq. A: \(a.oldestSeq) B: \(b.oldestSeq)" }
    if a.usage != b.usage { return "the usage.\nA: \(a.usage)\nB: \(b.usage)" }
    if a.limitWindows != b.limitWindows { return "the limit windows.\nA: \(a.limitWindows)\nB: \(b.limitWindows)" }
    if a.chat != b.chat { return "the record of the chat.\nA: \(a.chat)\nB: \(b.chat)" }
    return a == b ? nil : "a field that this function does not name"
}

/// The same in the middle of the run, at a moment when both clients hold
/// the same last stored event: the first difference in what the stored
/// events give. An item that streams is left out, since a transient event
/// can still be on its way to one of the two. B can hold fewer rows than
/// A: a reset gave it the newest turns only.
private func firstStoredDifference(_ a: ChatState, _ b: ChatState) -> String? {
    if a.queue != b.queue { return "the queue.\nA: \(a.queue)\nB: \(b.queue)" }
    if a.approvals != b.approvals { return "the approvals.\nA: \(a.approvals)\nB: \(b.approvals)" }
    if a.sessionState != b.sessionState { return "the state. A: \(a.sessionState) B: \(b.sessionState)" }
    let rowsB = b.entries.filter { !$0.isStreaming }.suffix(40)
    let rowsA = a.entries.filter { !$0.isStreaming }.suffix(rowsB.count)
    for (rowA, rowB) in zip(rowsA, rowsB) where rowA != rowB { return "a row.\nA: \(rowA)\nB: \(rowB)" }
    if a.oldestSeq == b.oldestSeq, a.entries.filter({ !$0.isStreaming }).count != b.entries.filter({ !$0.isStreaming }).count {
        return "the count of rows. A: \(a.entries.count) B: \(b.entries.count)"
    }
    // After a reset the host sends the newest turns again (CONTRACTS-3.md
    // 11.2 rule 2). The newest of them can be the one that runs.
    let (turnsA, turnsB) = (turnRows(a), turnRows(b))
    if turnsB < min(turnsA, Limits.sessionReplayTurns - 1) { return "the turns that B holds: \(turnsB) of \(turnsA)" }
    return nil
}

/// The texts of the notices of a chat: what the engine said went wrong.
private func notices(_ state: ChatState) -> [String] {
    state.entries.compactMap { if case .notice(let notice) = $0.body { notice.text } else { nil } }
}

/// How many rows are the end of a turn.
private func turnRows(_ state: ChatState) -> Int {
    state.entries.count { if case .turn = $0.body { true } else { false } }
}

private func block(_ text: String) -> PWPromptBlock {
    var block = PWPromptBlock()
    block.text = text
    return block
}

// MARK: - The test

@Test(.timeLimit(.minutes(2))) @MainActor func p310_aThousandCutsOfTheChatStreamLoseNothing() async throws {
    let cuts = 1_000
    let seed = ProcessInfo.processInfo.environment["P310_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...999_999_999)
    print("p310: seed \(seed). The same cuts again: P310_SEED=\(seed) swift test --filter p310_")
    let started = ContinuousClock.now
    let rig = try await Rig()
    let proxy: CutProxy
    do {
        proxy = try CutProxy(path: rig.top.appendingPathComponent("cut.sock").path, engine: rig.socket, seed: seed, cuts: cuts)
    } catch {
        await rig.stop()
        throw error
    }
    let log = FileManager.default.temporaryDirectory.appendingPathComponent("p310-\(seed)-engine.log")
    let held: Bool
    do {
        held = try await run(rig, proxy, seed: seed, started: started)
    } catch {
        proxy.stop()
        await rig.stop(keepLogAs: log)
        throw error
    }
    proxy.stop()
    await rig.stop(keepLogAs: held ? nil : log)
}

/// Returns true when the two clients ended with the same chat and every
/// event came in order.
@MainActor
private func run(_ rig: Rig, _ proxy: CutProxy, seed: UInt64, started: ContinuousClock.Instant) async throws -> Bool {
    let cuts = proxy.total
    // Client A is never cut. It makes the chat and sends every prompt, with
    // the command alone: its `ChatModel` only watches, as the one of B does.
    let a = try await rig.client(on: rig.socket)
    try await eventually("the workspace is listed") { a.work.workspaces.first?.state == .ready }
    let chatID = try await a.connection.createChat(workspaceID: a.work.workspaces[0].workspaceID).chatID
    let chatA = await a.watch(chatID)
    try await eventually("the first reset of A") { a.resets == 1 }

    // Client B goes through the proxy, which cuts from its first connection on.
    let b = try await rig.client(on: proxy.path)
    let chatB = await b.watch(chatID)

    // The prompts have their own numbers, so the cuts of a seed do not depend on them.
    var random = SeededRandom(state: seed ^ 0x5DEE_CE66)
    var sent = 0
    var ahead = 2
    // The first turn of the recording waits for the answer to its approval. The later ones do not.
    var answered = false
    // Two outages, each longer than the turns that a reset sends: B is too
    // far behind after them and gets a reset (CONTRACTS-3.md 11.2 rule 2).
    var outages = [cuts * 3 / 10, cuts * 7 / 10]
    var outageEnds: Int?
    /// The moments in the run at which both clients held the same last event, and were compared.
    var compared = 0
    var comparedAt: UInt64 = 0
    var comparedWith = (queue: 0, approvals: 0)
    let limit = started + .seconds(100)
    while proxy.counts.cuts < cuts {
        guard ContinuousClock.now < limit else {
            Issue.record(
                """
                seed \(seed): only \(proxy.counts.cuts) cuts in 100 seconds. \(sent) prompts, \(a.turnsEnded) turns ended. \
                A holds event \(chatA.state.lastSeq) and B holds event \(chatB.state.lastSeq). What A saw: \(a.faults). \
                What B saw: \(b.faults). The notices of the chat: \(notices(chatA.state)). \(proxy.counts)
                """)
            throw Stopped()
        }
        if let end = outageEnds {
            if a.turnsEnded >= end {
                outageEnds = nil
                proxy.release()
            }
        } else if let at = outages.first, proxy.counts.cuts >= at {
            outages.removeFirst()
            proxy.hold()
            outageEnds = a.turnsEnded + Limits.sessionReplayTurns + 3
        }
        if !answered, let approval = chatA.state.approvals.first {
            answered = true
            try await a.connection.answerApproval(approval.id, in: chatID, decision: .allowOnce)
        }
        let (stateA, stateB) = (chatA.state, chatB.state)
        if stateA.lastSeq == stateB.lastSeq, stateA.lastSeq > comparedAt {
            comparedAt = stateA.lastSeq
            compared += 1
            if !stateA.queue.isEmpty { comparedWith.queue += 1 }
            if !stateA.approvals.isEmpty { comparedWith.approvals += 1 }
            if let difference = firstStoredDifference(stateA, stateB) {
                Issue.record("seed \(seed): after \(proxy.counts.cuts) cuts, at event \(comparedAt), A and B differ in \(difference)")
                throw Stopped()
            }
        }
        // A few prompts are always on their way, so text streams and prompts wait while B is cut.
        if sent - a.turnsEnded < ahead {
            sent += 1
            ahead = Int.random(in: 1...3, using: &random)
            let filler = String(repeating: "x", count: Int.random(in: 0...1_500, using: &random))
            let status = try await a.connection.sendPrompt([block("Prompt \(sent) of the test of the cuts. \(filler)")], to: chatID)
            #expect(status.state == .accepted || status.state == .delivered)
        } else {
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    // The cuts are over. One more outage: the chat comes to rest and gets a
    // new title while B is away, so B comes back to a chat where nothing
    // more happens.
    proxy.hold()
    try await eventually("every turn ended for A") { a.turnsEnded == sent && chatA.state.sessionState == .idle && chatA.state.queue.isEmpty }
    let title = "After \(cuts) cuts"
    #expect(try await a.connection.updateChat(chatID, title: title).title == title)
    try await eventually("A has the new title") { chatA.state.chat.title == title }
    proxy.release()
    do {
        try await eventually("B is caught up") { chatB.state.lastSeq == chatA.state.lastSeq }
    } catch {
        Issue.record(
            """
            seed \(seed): B stays behind. A holds event \(chatA.state.lastSeq) and B holds event \(chatB.state.lastSeq). \
            The connection of B: \(b.states.suffix(4)). What B saw: \(b.faults). \(proxy.counts)
            """)
        throw error
    }
    // A reset left B with the newest turns only. It reads the older ones, as a view that scrolls up does.
    while chatB.state.hasOlder { try await chatB.loadOlder() }
    while chatA.state.hasOlder { try await chatA.loadOlder() }
    // The record of the chat comes on the `host` stream, beside the events of the chat.
    try? await eventually("the record of the chat is the same", seconds: 5) { chatA.state.chat == chatB.state.chat }

    let counts = proxy.counts
    let seconds = (ContinuousClock.now - started) / .seconds(1)
    print(
        """
        p310: seed \(seed), \(String(format: "%.1f", seconds)) s. \(counts.cuts) cuts on \(counts.connections) connections: \
        \(counts.inHandshake) before the end of welcome, \(counts.inStream) in the events of the chat, \(counts.insideFrame) inside a frame, \
        \(counts.byBytes) by a byte count. \
        \(sent) turns, \(chatA.state.lastSeq) stored events, \(chatA.state.entries.count) rows. \
        B: \(b.resets) resets \(counts.resets.map { "\($0.key) \($0.value)" }.sorted()), \(counts.resumeCurrent) resume_current, \
        \(b.stored) stored events and \(counts.sessionEvents) events on the wire, \(b.grew) deltas in rows (A: \(a.grew)), \(b.startedAgain) items that it met again in their middle. \
        Compared in the run: \(compared) times, \(comparedWith.queue) with a queue, \(comparedWith.approvals) with an approval.
        """)

    let (stateA, stateB) = (chatA.state, chatB.state)
    let difference = firstDifference(stateA, stateB)
    #expect(difference == nil, "seed \(seed): A and B differ in \(difference ?? "")")
    // In two steps: a failure of this line must not print two whole chats.
    let same = stateA == stateB
    #expect(same, "seed \(seed): the two states are not equal")
    #expect(stateB.chat.title == title)
    #expect(stateA.queue.isEmpty && stateA.approvals.isEmpty && !stateA.entries.contains { $0.isStreaming })
    // Every stored event came one time and in order, to both.
    #expect(a.faults.isEmpty && a.resets == 1, "seed \(seed): the client that was never cut: \(a.faults), \(a.resets) resets")
    #expect(a.stored == Int(stateA.lastSeq))
    #expect(b.faults.isEmpty, "seed \(seed): \(b.faults)")
    // What an item showed in B while it streamed is a start of what it
    // showed in A, which got every delta: none was applied two times or at
    // a wrong place (CONTRACTS-3.md 5.5, and 11.2 rule 5 after a cut).
    for (id, text) in b.streamed.sorted(by: { $0.key < $1.key }) where a.streamed[id]?.hasPrefix(text) != true {
        Issue.record("seed \(seed): B showed \(text.debugDescription) for the item \(id). A showed \(a.streamed[id]?.debugDescription ?? "nothing")")
    }
    // And the text of an answer that streamed is the start of the stored one.
    for entry in stateA.entries {
        guard case .item(let item) = entry.body, item.kind == .assistantText, let text = a.streamed[entry.id] else { continue }
        #expect(item.text.hasPrefix(text), "seed \(seed): the item \(entry.id) showed \(text.debugDescription) and ended as \(item.text.debugDescription)")
    }

    // The test did what it claims.
    #expect(counts.cuts == cuts)
    #expect(counts.inHandshake >= cuts / 20, "cuts in the handshake: \(counts.inHandshake)")
    #expect(counts.insideFrame >= cuts / 5, "cuts inside a frame: \(counts.insideFrame)")
    #expect(counts.inStream >= cuts / 8, "cuts in the events of the chat: \(counts.inStream)")
    #expect(counts.resumeCurrent >= cuts / 4, "resume_current: \(counts.resumeCurrent)")
    #expect(b.resets >= 3 && (counts.resets[.tooFarBehind] ?? 0) >= 2, "one reset for each outage: \(b.resets), \(counts.resets)")
    #expect(sent >= 2 * Limits.sessionReplayTurns)
    // Each turn: the prompt, the tool call, the text and the end; and one row for each start of the agent (part 12).
    let starts = stateA.entries.filter { if case .start = $0.body { true } else { false } }.count
    #expect(starts >= 1 && stateA.entries.count == 4 * sent + starts, "\(stateA.entries.count) rows for \(sent) turns and \(starts) starts")
    #expect(a.grew >= 6 * sent && b.grew >= sent, "deltas that reached the rows: A \(a.grew), B \(b.grew)")
    #expect(a.startedAgain == 0 && b.startedAgain >= cuts / 100, "items that B met again in their middle: \(b.startedAgain)")
    #expect(compared >= 20 && comparedWith.queue >= 5, "compared in the run: \(compared), \(comparedWith)")
    return same && a.faults.isEmpty && b.faults.isEmpty
}
