import CryptoKit
import Foundation
import Testing

@testable import PitwallKit

// Tests of card A712: the compatibility of PitwallKit of today with a host of
// protocol 1 (CONTRACTS-7.md 6.3). The frozen session lives at
// `tests/fixtures/protocol/v1/`; it is read, never copied.

private let fixtureDir = repoRoot.appendingPathComponent("tests/fixtures/protocol/v1")
private let sessionURL = fixtureDir.appendingPathComponent("session.jsonl")
private let expectedURL = fixtureDir.appendingPathComponent("expected-client.json")

/// Short waits: the recorded connections answer at once.
private let compatTiming = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 5, reconnectDelays: [0])

// MARK: - The form of `expected-client.json`

private struct CompatDigest: Codable, Equatable {
    var bytes: Int
    var sha256: String
}

private struct CompatTerminal: Codable, Equatable {
    var terminalID: String
    var cols: Int
    var rows: Int
    var state: String

    enum CodingKeys: String, CodingKey {
        case terminalID = "terminal_id"
        case cols, rows, state
    }
}

private struct CompatWorkspace: Codable, Equatable {
    var workspaceID: String
    var name: String
    var state: String

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
        case name, state
    }
}

private struct CompatChat: Codable, Equatable {
    var chatID: String
    var workspaceID: String
    var title: String
    var state: String
    var entries: [[String]]

    enum CodingKeys: String, CodingKey {
        case chatID = "chat_id"
        case workspaceID = "workspace_id"
        case title, state, entries
    }
}

private struct CompatTerminalBytes: Codable, Equatable {
    var terminalID: String
    var snapshot: CompatDigest
    var log: CompatDigest

    enum CodingKeys: String, CodingKey {
        case terminalID = "terminal_id"
        case snapshot, log
    }
}

private struct CompatSnapshot: Codable, Equatable {
    var terminals: [CompatTerminal]
    var workspaces: [CompatWorkspace]
    var chats: [CompatChat]
    var terminalBytes: [CompatTerminalBytes]

    enum CodingKeys: String, CodingKey {
        case terminals, workspaces, chats
        case terminalBytes = "terminal_bytes"
    }
}

private enum CompatError: Error, Equatable, CustomStringConvertible {
    /// The stores of PitwallKit and the frozen expected value differ.
    case mismatch(String)
    /// A recorded frame that the test needed was not there.
    case unexpected(String)
    /// A wait ended before what it waited for came.
    case timeout(String)

    var description: String {
        switch self {
        case .mismatch(let text): return text
        case .unexpected(let text): return text
        case .timeout(let text): return "not in time: \(text)"
        }
    }
}

/// The comparison of the first test. A failure names what differs.
private func compare(_ got: CompatSnapshot, _ want: CompatSnapshot) throws {
    if got.terminals != want.terminals {
        throw CompatError.mismatch("terminals differ: \(terminalDifference(got.terminals, want.terminals))")
    }
    if got.workspaces != want.workspaces {
        throw CompatError.mismatch("workspaces differ: the store has \(got.workspaces), the expected \(want.workspaces)")
    }
    if got.chats != want.chats {
        throw CompatError.mismatch("chats differ: the store has \(got.chats), the expected \(want.chats)")
    }
    if got.terminalBytes != want.terminalBytes {
        throw CompatError.mismatch("terminal bytes differ: the store has \(got.terminalBytes), the expected \(want.terminalBytes)")
    }
}

private func terminalDifference(_ got: [CompatTerminal], _ want: [CompatTerminal]) -> String {
    for expected in want {
        guard let found = got.first(where: { $0.terminalID == expected.terminalID }) else {
            return "the store has no terminal \(expected.terminalID)"
        }
        if found != expected {
            return "terminal \(expected.terminalID): the store has cols \(found.cols), rows \(found.rows), state \(found.state), "
                + "the expected has cols \(expected.cols), rows \(expected.rows), state \(expected.state)"
        }
    }
    for found in got where !want.contains(where: { $0.terminalID == found.terminalID }) {
        return "the store has an extra terminal \(found.terminalID)"
    }
    return "the order differs: the store has \(got), the expected \(want)"
}

private func expectedSnapshot() throws -> CompatSnapshot {
    try JSONDecoder().decode(CompatSnapshot.self, from: Data(contentsOf: expectedURL))
}

// MARK: - The state of the app: the stores of PitwallKit, as the app feeds them

/// The state that the app holds, fed exactly as `AppModel` feeds it: the two
/// stores of the `host` stream (`HostStore`, `WorkStore`), a real `ChatModel`
/// for the chat, and a terminal surface per terminal (`reset`, `feed`). No
/// value here comes from a fold of the raw events.
@MainActor
private final class CompatApp {
    /// The bytes that a terminal view is fed, and the state of the `host`
    /// stream. The app reads `HostStore` and `WorkStore` for the rest.
    private(set) var host = HostState()
    private(set) var work = WorkState()
    /// The terminals that left the store, as the frozen value names them.
    private(set) var removed: [TerminalRecord] = []
    private(set) var readyCount = 0
    private var catchingUp: [String: Bool] = [:]
    /// True while a terminal is behind: what the app feeds its view is a
    /// snapshot. The `TerminalSurface` protocol does not tell snapshot from
    /// log, so the test uses the same window (`reset`, then bytes, then
    /// current) that `AppModel` uses.
    private var inSnapshot: [String: Bool] = [:]
    private var snapshotBytes: [String: Data] = [:]
    private var logBytes: [String: Data] = [:]
    private var byteOrder: [String] = []
    private(set) var chatModel: ChatModel?

    func makeChat(_ chatID: String, connection: Connection) {
        chatModel = ChatModel(chatID: chatID, connection: connection)
    }

    var approvals: [ChatApproval] { chatModel?.state.approvals ?? [] }
    var firstApprovalID: String? { approvals.first?.id }
    var hasApproval: Bool { !approvals.isEmpty }
    var chatEntryCount: Int {
        (chatModel?.state.entries ?? []).filter { entry in
            if case .item = entry.body { return true }
            return false
        }.count
    }

    /// The record of the chat from `WorkStore`, where the `chat_upserted` and
    /// the snapshot rules of the README apply.
    var chatRecord: PWChat? {
        guard let model = chatModel else { return nil }
        return work.chats.first { $0.chatID == model.chatID }
    }

    var removedTerminalIDs: Set<String> { Set(removed.map(\.id)) }

    func terminal(_ id: String) -> TerminalRecord? { host.terminals.first { $0.id == id } }
    func isCatchingUp(_ id: String) -> Bool { catchingUp[id] == true }
    func logBytes(_ id: String) -> Data { logBytes[id] ?? Data() }
    func logContains(_ id: String, _ text: String) -> Bool {
        logBytes[id]?.range(of: Data(text.utf8)) != nil
    }

    /// The tool call row of the chat, when it is held. Used to see that the
    /// last `item_completed` of the tool call replaced the one before it.
    var completedToolCall: PWItem? {
        for entry in chatModel?.state.entries ?? [] {
            if case .item(let item) = entry.body, item.kind == .toolCall, item.status == .completed { return item }
        }
        return nil
    }

    func connectionEvent(_ event: ConnectionEvent) {
        switch event {
        case .state(let state):
            if state == .ready { readyCount += 1 }
        case .host(let message):
            hostMessage(message)
        case .terminalReset(let terminalID, _, _):
            inSnapshot[terminalID] = true
        case .terminalOutput(let terminalID, let bytes):
            terminalOutput(terminalID, bytes)
        case .terminalCatchingUp(let terminalID, let behind):
            catchingUp[terminalID] = behind
            inSnapshot[terminalID] = behind
        default:
            break
        }
    }

    func chatEvent(_ event: ChatEvent) {
        chatModel?.receive(event)
    }

    private func hostMessage(_ message: PWHostMessage) {
        let before = host.terminals
        _ = HostStore.reduce(&host, message)
        // A terminal that left the store was removed. The entry stays here
        // only to say that it existed, as the README of the frozen folder says.
        for terminal in before where !host.terminals.contains(where: { $0.id == terminal.id }) {
            if !removed.contains(where: { $0.id == terminal.id }) { removed.append(terminal) }
        }
        _ = WorkStore.reduce(&work, message)
        // The record of the chat, as `AppModel` feeds `ChatModel`: a
        // `chat_upserted`, or the snapshot of a host reset.
        chatModel?.receive(message)
    }

    private func terminalOutput(_ terminalID: String, _ bytes: Data) {
        if !byteOrder.contains(terminalID) { byteOrder.append(terminalID) }
        if inSnapshot[terminalID] == true {
            snapshotBytes[terminalID, default: Data()].append(bytes)
        } else {
            logBytes[terminalID, default: Data()].append(bytes)
        }
    }

    func snapshot(names: [String: String]) -> CompatSnapshot {
        var terminals: [CompatTerminal] = []
        for terminal in host.terminals {
            terminals.append(
                CompatTerminal(terminalID: names[terminal.id] ?? terminal.id, cols: terminal.cols, rows: terminal.rows, state: "open"))
        }
        for terminal in removed {
            terminals.append(
                CompatTerminal(terminalID: names[terminal.id] ?? terminal.id, cols: terminal.cols, rows: terminal.rows, state: "removed"))
        }
        let workspaces = work.workspaces.map {
            CompatWorkspace(workspaceID: names[$0.workspaceID] ?? $0.workspaceID, name: $0.name, state: Self.workspaceState($0.state))
        }
        var chats: [CompatChat] = []
        // The record from `WorkStore`, the rows from the real `ChatModel`.
        if let record = chatRecord, let model = chatModel {
            chats.append(
                CompatChat(
                    chatID: names[record.chatID] ?? record.chatID,
                    workspaceID: names[record.workspaceID] ?? record.workspaceID,
                    title: record.title,
                    state: Self.sessionState(record.state),
                    entries: Self.itemEntries(model.state.entries)))
        }
        let bytes = byteOrder.map { id in
            CompatTerminalBytes(
                terminalID: names[id] ?? id,
                snapshot: Self.digest(snapshotBytes[id] ?? Data()),
                log: Self.digest(logBytes[id] ?? Data()))
        }
        return CompatSnapshot(terminals: terminals, workspaces: workspaces, chats: chats, terminalBytes: bytes)
    }

    private static func itemEntries(_ entries: [ChatEntry]) -> [[String]] {
        entries.compactMap { entry in
            guard case .item(let item) = entry.body else { return nil }
            return [itemKind(item.kind), itemText(item)]
        }
    }

    /// The name of a kind of the proto, not of Swift: `ITEM_KIND_USER_MESSAGE`
    /// is `user_message`.
    private static func itemKind(_ kind: PWItemKind) -> String {
        switch kind {
        case .userMessage: return "user_message"
        case .assistantText: return "assistant_text"
        case .reasoning: return "reasoning"
        case .toolCall: return "tool_call"
        case .unspecified: return "unspecified"
        case .UNRECOGNIZED: return "unrecognized"
        }
    }

    private static func itemText(_ item: PWItem) -> String {
        switch item.kind {
        case .toolCall:
            return item.name
        case .userMessage:
            return item.blocks.compactMap { block in
                if case .text(let text)? = block.block { return text }
                return nil
            }.joined(separator: "\n")
        default:
            return item.text
        }
    }

    private static func workspaceState(_ state: PWWorkspaceState) -> String {
        switch state {
        case .ready: return "ready"
        case .creating: return "creating"
        case .failed: return "failed"
        case .archiving: return "archiving"
        case .archived: return "archived"
        case .restoring: return "restoring"
        case .moved: return "moved"
        // Part 8 (CONTRACTS-8.md 3.3): a host of protocol 1 never sends it.
        case .moving: return "moving"
        case .unspecified: return "unspecified"
        case .UNRECOGNIZED: return "unrecognized"
        }
    }

    private static func sessionState(_ state: PWSessionState) -> String {
        switch state {
        case .idle: return "idle"
        case .starting: return "starting"
        case .running: return "running"
        case .requiresAction: return "requires_action"
        case .compacting: return "compacting"
        case .limitWait: return "limit_wait"
        case .exited: return "exited"
        case .unspecified: return "unspecified"
        case .UNRECOGNIZED: return "unrecognized"
        }
    }

    private static func digest(_ data: Data) -> CompatDigest {
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return CompatDigest(bytes: data.count, sha256: hex)
    }
}

// MARK: - The run

private struct CompatRun {
    let app: CompatApp
    let dialer: ReplayDialer
}

@MainActor
private func runReplay() async throws -> CompatRun {
    let lines = try ReplaySession.lines(url: sessionURL)
    let dialer = ReplayDialer(connections: ReplaySession.byConnection(lines))
    let connection = Connection(
        dialer: dialer, credentials: Credentials(deviceID: PitwallID.make(), token: "t", build: "dev"), timing: compatTiming)
    let app = CompatApp()
    let events = Task { @MainActor in
        for await event in connection.events { app.connectionEvent(event) }
    }
    let chats = Task { @MainActor in
        for await event in connection.chatEvents { app.chatEvent(event) }
    }
    do {
        try await drive(connection, dialer, app, lines)
    } catch {
        events.cancel()
        chats.cancel()
        await connection.stop()
        if let compat = error as? CompatError, case .timeout(let text) = compat {
            let mismatches = await dialer.allMismatches()
            let failure = await connection.lastFailure
            throw CompatError.timeout("\(text); mismatches: \(mismatches); lastFailure: \(failure ?? "none")")
        }
        throw error
    }
    await connection.stop()
    events.cancel()
    chats.cancel()
    return CompatRun(app: app, dialer: dialer)
}

/// Drives PitwallKit as the app does, in the order of the recording: the host
/// stream is subscribed by the connection itself; the test opens the terminal,
/// types, resizes, creates the chat, sends the prompt, answers the approval
/// and pings; then the transport cuts after connection 1, and the client
/// reconnects and resumes. After each step that the app would show, the test
/// checks the state of that moment from the stores.
@MainActor
private func drive(_ connection: Connection, _ dialer: ReplayDialer, _ app: CompatApp, _ lines: [ReplayLine]) async throws {
    await connection.start()
    try await waitUntil("ready on the first connection") { app.readyCount >= 1 }

    var terminalID = ""
    for line in lines where line.conn == 1 && line.direction == .client {
        guard let decoded = try? FrameCodec.decodeFromClient(line.frame) else { continue }
        switch decoded {
        case .input(_, let payload):
            await connection.sendInput(payload, to: terminalID)
            try await waitUntil("the first input to reach the host") { await dialer.inputMatchCount() >= 1 }
            try await waitUntil("the output with pitwall-v1") { app.logContains(terminalID, "pitwall-v1") }
        case .message(let message):
            guard let body = message.body else { continue }
            switch body {
            case .hello, .subscribe:
                continue
            case .ping:
                await connection.probe()
            case .command(let command):
                guard let commandBody = command.body else { continue }
                switch commandBody {
                case .openTerminal(let open):
                    let result = try await connection.run(.openTerminal(open))
                    guard case .terminal(let info)? = result.result else { throw CompatError.unexpected("the open_terminal result") }
                    terminalID = info.terminalID
                    await connection.watchTerminal(terminalID)
                    // The terminal is open in the store, at the size of the open.
                    try await waitUntil("the terminal opened in the store") { app.terminal(terminalID)?.cols == 80 }
                    #expect(app.terminal(terminalID)?.rows == 24, "the opened terminal has the rows of the open")
                    #expect(app.terminal(terminalID)?.state == .running, "the opened terminal runs")
                case .resizeTerminal(let resize):
                    _ = try await connection.run(.resizeTerminal(resize))
                    // The store follows the resize at once.
                    try await waitUntil("the resize in the store") { app.terminal(terminalID)?.cols == 100 }
                    #expect(app.terminal(terminalID)?.rows == 30, "the resized terminal has the rows of the resize")
                case .createChat(let create):
                    let result = try await connection.run(.createChat(create))
                    guard case .chat(let chat)? = result.result else { throw CompatError.unexpected("the create_chat result") }
                    app.makeChat(chat.chatID, connection: connection)
                    await connection.watchChat(chat.chatID)
                case .sendPrompt(let send):
                    _ = try await connection.sendPrompt(send.blocks, to: send.chatID)
                    try await waitUntil("the approval of the chat") { app.hasApproval }
                case .answerApproval(let answer):
                    // The request ID comes from the store that the app shows.
                    guard let requestID = app.firstApprovalID else { throw CompatError.unexpected("the approval in the store") }
                    try await connection.answerApproval(requestID, in: answer.chatID, decision: answer.decision, message: answer.message)
                    try await waitUntil("the approval resolved") { !app.hasApproval }
                default:
                    break
                }
            default:
                continue
            }
        }
    }

    // At the end of the turn: the chat holds its four rows and the record of
    // the chat is the one of the `host` stream.
    try await waitUntil("the turn completed in the chat") { app.chatEntryCount == 4 }
    try await waitUntil("the chat idle after the turn") { app.chatRecord?.state == .idle }
    #expect(app.chatRecord?.title == "Write pitwall-v1 into pitwall-v1.txt.", "the chat record holds its title")
    #expect(app.completedToolCall?.output == "File created successfully at: pitwall-v1.txt", "the tool call holds its completed output")

    // The transport cuts after connection 1; the client reconnects and resumes.
    let resumedTerminalID = terminalID
    try await waitUntil("the second connection") { await dialer.dials >= 2 }
    try await waitUntil("ready on the second connection") { app.readyCount >= 2 }
    try await waitUntil("the terminal current again") { app.isCatchingUp(resumedTerminalID) == false }
    // The resume keeps the terminal, at the size of the turn.
    try await waitUntil("the terminal in the store after the resume") { app.terminal(resumedTerminalID)?.cols == 100 }
    #expect(app.terminal(resumedTerminalID)?.rows == 30, "the resumed terminal has the rows of the turn")
    #expect(app.terminal(resumedTerminalID)?.state == .running, "the resumed terminal runs")
    #expect(!app.removedTerminalIDs.contains(resumedTerminalID), "the resume did not remove the terminal")

    let secondInput = try firstInput(lines, conn: 2)
    await connection.sendInput(secondInput, to: terminalID)
    try await waitUntil("the second input to reach the host") { await dialer.inputMatchCount() >= 2 }

    let close = try firstCloseTerminal(lines, conn: 2)
    _ = try await connection.run(.closeTerminal(close))
    try await waitUntil("the terminal removed in the store") { app.removedTerminalIDs.contains(resumedTerminalID) }
}

private func firstInput(_ lines: [ReplayLine], conn: Int) throws -> Data {
    for line in lines where line.conn == conn && line.direction == .client {
        if let decoded = try? FrameCodec.decodeFromClient(line.frame), case .input(_, let payload) = decoded { return Data(payload) }
    }
    throw CompatError.unexpected("a recorded input on connection \(conn)")
}

private func firstCloseTerminal(_ lines: [ReplayLine], conn: Int) throws -> PWCloseTerminal {
    for line in lines where line.conn == conn && line.direction == .client {
        guard let decoded = try? FrameCodec.decodeFromClient(line.frame), case .message(let message) = decoded,
            let body = message.body, case .command(let command) = body, let commandBody = command.body,
            case .closeTerminal(let close) = commandBody
        else { continue }
        return close
    }
    throw CompatError.unexpected("a recorded close_terminal on connection \(conn)")
}

@MainActor
private func waitUntil(_ what: String, seconds: Double = 15, _ condition: @MainActor () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    throw CompatError.timeout(what)
}

// MARK: - The tests

@Test @MainActor func a712_old_host_to_new_client() async throws {
    let run = try await runReplay()
    // Every recorded connection was played to its end by the live client, and
    // none was closed before that: a frame that the client never sent is a
    // failure with the step where the recording stopped.
    let results = await run.dialer.connectionResults()
    #expect(results.count == run.dialer.connectionCount, "the recording holds two connections")
    for (index, result) in results.enumerated() {
        #expect(result.finished, "connection \(index + 1): \(result.note ?? "the recording did not end")")
        #expect(!result.early, "connection \(index + 1) was closed before the recording ended")
    }
    // Nothing was sent that the recording does not have (but what 6.3 calls
    // volatile), and every resume matched its stream and position.
    let mismatches = await run.dialer.allMismatches()
    #expect(mismatches.isEmpty, "the client did not follow the recording: \(mismatches)")

    let names = try ReplaySession.nameMap(ReplaySession.lines(url: sessionURL))
    let got = run.app.snapshot(names: names)
    let want = try expectedSnapshot()
    try compare(got, want)
}

@Test @MainActor func a712_new_client_to_old_host() async throws {
    let run = try await runReplay()
    // Every frame that PitwallKit sent after `welcome` on each recorded
    // connection. `hello` is the first frame of a connection: it is sent
    // before the version is known (CONTRACTS-7.md 2.2, D23). Only it is left
    // out, never a later one.
    let byConnection = await run.dialer.clientFramesByConnection()
    var records = Data()
    var count = 0
    for (index, frames) in byConnection.enumerated() where index < run.dialer.connectionCount {
        #expect(frames.isEmpty == false, "connection \(index + 1) sent no frame")
        for frame in frames.dropFirst() {
            records.append(try RecordCodec.encode(frame))
            count += 1
        }
    }
    #expect(count > 0, "the client sent frames after welcome")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("pw-a712-\(UUID().uuidString).records")
    try records.write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }

    let schema = fixtureDir.appendingPathComponent("pitwall.proto")
    let script = repoRoot.appendingPathComponent("scripts/proto-compat.py")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["python3", script.path, "frames", "--schema", schema.path, "--from", "client", file.path]
    process.standardOutput = FileHandle.nullDevice
    let errorPipe = Pipe()
    process.standardError = errorPipe
    try process.run()
    // A time limit on the wait: a script that hangs must not hang the test.
    let deadline = Date().addingTimeInterval(30)
    while process.isRunning && Date() < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    if process.isRunning {
        process.terminate()
        throw CompatError.timeout("scripts/proto-compat.py did not end in 30 seconds")
    }
    let error = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    #expect(
        process.terminationStatus == 0,
        "a frame of the client is not in the schema of protocol 1:\n\(error)")
}

@Test @MainActor func a712_theReplayNoticesAWrongStore() async throws {
    let run = try await runReplay()
    let names = try ReplaySession.nameMap(ReplaySession.lines(url: sessionURL))
    let got = run.app.snapshot(names: names)
    var want = try expectedSnapshot()
    try #require(!want.terminals.isEmpty, "the frozen value holds a terminal")
    let terminalID = want.terminals[0].terminalID
    want.terminals[0].cols += 100
    let error = #expect(throws: CompatError.self) { try compare(got, want) }
    #expect(error?.description.contains("cols") == true, "the text names what differs: \(error?.description ?? "none")")
    #expect(error?.description.contains(terminalID) == true, "the text names the terminal: \(error?.description ?? "none")")
}

@Test func a712_theIdNamesFollowTheFrozenRule() throws {
    let names = try ReplaySession.nameMap(ReplaySession.lines(url: sessionURL))
    #expect(names["e47bea01-8320-46b1-93ea-4e3bb940da40"] == "<id:6>", "the workspace")
    #expect(names["2ccaf9b5-be0d-4613-b5be-6ef3ab68d8e6"] == "<id:8>", "the terminal")
    #expect(names["2378c05d-698a-4a3f-a2d7-45b20c890489"] == "<id:11>", "the chat")
    #expect(names.count == 18, "the session uses 18 IDs")
}
