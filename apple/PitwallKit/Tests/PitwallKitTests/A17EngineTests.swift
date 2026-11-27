import Foundation
import os
import Testing

@testable import PitwallKit

// Tests of card A17 against a real Local engine: `pitwalld --role local` on
// a root in /tmp, whose `claude` is the replay agent of
// `tests/claude-stream`. No real agent runs. They need the two engine
// programs: `cargo build -p pitwall-cli` in `engine/`.

// MARK: - The engine and its clients

/// Dials the local socket. A test can close the transport, and hold the
/// next dial until it lets go.
private final class CuttableDialer: TransportDialer {
    private struct State {
        var held = false
        var transport: (any Transport)?
    }

    private let inner: LocalSocketDialer
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(socket: String) {
        inner = LocalSocketDialer(path: socket)
    }

    func dial() async throws -> any Transport {
        while state.withLock({ $0.held }) { try await Task.sleep(for: .milliseconds(10)) }
        let transport = try await inner.dial()
        state.withLock { $0.transport = transport }
        return transport
    }

    /// Closes the connection. `hold`: no new one until `release`.
    func cut(hold: Bool) async {
        let transport = state.withLock { state in
            state.held = hold
            return state.transport
        }
        await transport?.close()
    }

    func release() {
        state.withLock { $0.held = false }
    }
}

private struct NotInTime: Error {}

/// Waits until `done`, at most `seconds`. The clients of a test work on the
/// main actor while this sleeps.
@MainActor
private func eventually(_ what: String, seconds: Double = 30, _ done: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !(await done()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in \(seconds) seconds: \(what)")
            throw NotInTime()
        }
        try await Task.sleep(for: .milliseconds(10))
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

/// One device with its own connection: the stores that an app would keep.
@MainActor
private final class Client {
    let connection: Connection
    let dialer: CuttableDialer
    var work = WorkState()
    var states: [ConnectionState] = []
    private(set) var chats: [String: ChatModel] = [:]
    /// How many resets each chat got.
    var resets: [String: Int] = [:]
    /// The numbers of the stored events of each chat, as they came.
    var seqs: [String: [UInt64]] = [:]
    var failures: [String] = []
    private var readers: [Task<Void, Never>] = []

    init(socket: String, credentials: Credentials) {
        dialer = CuttableDialer(socket: socket)
        connection = Connection(
            dialer: dialer, credentials: credentials,
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 10, probeTimeout: 2, reconnectDelays: [0, 0.05]))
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
            for chat in chats.values { chat.receive(message) }
        default: break
        }
    }

    private func took(_ event: ChatEvent) {
        switch event {
        case .reset(let chatID, _): resets[chatID, default: 0] += 1
        case .event(let chatID, let event): if event.seq > 0 { seqs[chatID, default: []].append(event.seq) }
        case .streamFailed(let chatID, let code, let message): failures.append("\(chatID) \(code) \(message)")
        case .catchingUp: break
        }
        for chat in chats.values { chat.receive(event) }
    }

    /// Watches a chat. The answer has the first reset of its stream.
    func watch(_ chatID: String) async throws -> ChatModel {
        let chat = ChatModel(chatID: chatID, connection: connection)
        chats[chatID] = chat
        await connection.watchChat(chatID)
        try await eventually("the reset of the chat") { self.resets[chatID] != nil }
        return chat
    }

    /// The one workspace of the project of the rig.
    func workspaceID() async throws -> String {
        try await eventually("the workspace is listed") { self.work.workspaces.first?.state == .ready }
        return work.workspaces[0].workspaceID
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
    private let top: URL
    private let root: URL
    private let tool: URL
    private let engine = Process()
    /// The engine ends in the planned way when this closes (`--with-parent`).
    private let parent = Pipe()
    private var clients: [Client] = []

    /// `fixture` and `flags`: what the replay agent plays, for example "text" and "--loop".
    init(fixture: String, flags: String = "") async throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        tool = bin.appendingPathComponent("pitwall")
        let daemon = bin.appendingPathComponent("pitwalld")
        for program in [tool, daemon] {
            try #require(
                FileManager.default.isExecutableFile(atPath: program.path),
                "\(program.path) is missing. Run `cargo build -p pitwall-cli` in engine/ first")
        }
        // The real path: /tmp is a link. A short one: the path of a Unix socket is at most 103 bytes.
        top = URL(fileURLWithPath: "/private/tmp/pw-a17-\(UUID().uuidString.prefix(8).lowercased())")
        root = top.appendingPathComponent("e")
        let folder = top.appendingPathComponent("home/plain")
        for made in [root.appendingPathComponent("state"), folder] {
            try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        }
        try Data("plain\n".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        // The stand-in for `claude`: the engine starts this and nothing else.
        let claude = top.appendingPathComponent("claude")
        let replay = repoRoot.appendingPathComponent("tests/claude-stream/replay_agent.py").path
        try Data("#!/bin/sh\nexec python3 '\(replay)' --fixture \(fixture) \(flags) \"$@\"\n".utf8).write(to: claude)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        let settings = try JSONSerialization.data(withJSONObject: ["claude_path": claude.path])
        try settings.write(to: root.appendingPathComponent("state/settings.json"))

        engine.executableURL = daemon
        engine.arguments = ["--role", "local", "--with-parent", "--name", "A17 test", "--root", root.path]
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

    /// A new device with its own token, connected.
    func client() async throws -> Client {
        let deviceID = PitwallID.make()
        let made = try await run(["token", "new", "A17 device", "--device", deviceID])
        // The second line of `pitwall token new`: "token <token>".
        let token = made.output.split(separator: "\n").dropFirst().first.flatMap { $0.hasPrefix("token ") ? String($0.dropFirst(6)) : nil }
        let client = Client(
            socket: root.appendingPathComponent("state/pitwalld.sock").path,
            credentials: Credentials(deviceID: deviceID, token: try #require(token, "token new failed with status \(made.status)"), build: try await engineBuild()))
        clients.append(client)
        await client.connection.start()
        try await eventually("the connection is ready") { client.states.last == .ready }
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

    func stop() async {
        for client in clients { await client.stop() }
        try? parent.fileHandleForWriting.close()
        // The planned stop ends the agent processes. An engine that does not end is killed.
        try? await eventually("the engine ended", seconds: 15) { !self.engine.isRunning }
        if engine.isRunning { kill(engine.processIdentifier, SIGKILL) }
        try? FileManager.default.removeItem(at: top)
    }
}

/// Runs a test on its own engine, and stops the engine in every case.
@MainActor
private func withEngine(_ fixture: String, _ flags: String = "", _ test: @MainActor (Rig) async throws -> Void) async throws {
    let rig = try await Rig(fixture: fixture, flags: flags)
    do {
        try await test(rig)
    } catch {
        await rig.stop()
        throw error
    }
    await rig.stop()
}

// MARK: - What the tests read

private func block(_ text: String) -> PWPromptBlock {
    var block = PWPromptBlock()
    block.text = text
    return block
}

private func items(_ state: ChatState, _ kind: PWItemKind) -> [PWItem] {
    state.entries.compactMap { entry in
        if case .item(let item) = entry.body, item.kind == kind { return item }
        return nil
    }
}

private func turns(_ state: ChatState) -> [ChatTurn] {
    state.entries.compactMap { entry in
        if case .turn(let turn) = entry.body { return turn }
        return nil
    }
}

/// True when `count` turns ended and the chat is idle.
private func ended(_ state: ChatState, turns count: Int) -> Bool {
    state.sessionState == .idle && turns(state).filter { $0.completed != nil }.count == count
}

private func streaming(_ state: ChatState) -> PWItem? {
    guard case .item(let item)? = state.entries.last(where: \.isStreaming)?.body else { return nil }
    return item
}

/// Two clients hold the same chat: every row, the queue, the approvals, the
/// usage, the limits and the positions. The record is compared by what the
/// events of the chat give it. Its other fields are those of the moment of
/// each client's last reset or `chat_upserted`.
private func expectSame(_ first: ChatState, _ second: ChatState, _ what: Comment, at location: SourceLocation = #_sourceLocation) {
    #expect(first.entries.map(\.id) == second.entries.map(\.id), what, sourceLocation: location)
    #expect(first.entries == second.entries, what, sourceLocation: location)
    #expect(first.queue == second.queue, what, sourceLocation: location)
    #expect(first.approvals == second.approvals, what, sourceLocation: location)
    #expect(first.usage == second.usage, what, sourceLocation: location)
    #expect(first.limitWindows == second.limitWindows, what, sourceLocation: location)
    #expect(first.lastSeq == second.lastSeq, what, sourceLocation: location)
    #expect(first.oldestSeq == second.oldestSeq, what, sourceLocation: location)
    #expect(first.sessionState == second.sessionState, what, sourceLocation: location)
    #expect(first.chat.chatID == second.chat.chatID, what, sourceLocation: location)
}

// MARK: - The tests

@Test @MainActor func a17_aTurnOfTheFixtureTextEndsInTheStore() async throws {
    try await withEngine("text") { rig in
        let client = try await rig.client()
        let workspaceID = try await client.workspaceID()
        let created = try await client.connection.createChat(workspaceID: workspaceID)
        #expect(PitwallID.isValid(created.chatID))
        #expect((created.workspaceID, created.agent, created.state, created.title) == (workspaceID, "claude", .exited, ""))
        let chat = try await client.watch(created.chatID)
        #expect(chat.state.chat == created)
        #expect(chat.state.entries.isEmpty && !chat.state.hasOlder && chat.state.lastSeq == 0)

        try await chat.send([block("Reply with the single word: ready")])
        try await eventually("the turn ended") { ended(chat.state, turns: 1) }
        let state = chat.state
        // The prompt of the owner, the answer of the fixture, the end of the turn.
        let prompts = items(state, .userMessage)
        #expect(prompts.map(\.blocks) == [[block("Reply with the single word: ready")]])
        #expect(prompts.first?.itemID.hasPrefix("prompt-") == true)
        let answers = items(state, .assistantText)
        #expect(answers.map(\.text) == ["ready"])
        #expect(answers.first?.model == "claude-haiku-5-5")
        // And the line of the start of the agent (part 12), before the answer.
        #expect(state.entries.count == 4 && state.entries.contains { $0.id.hasPrefix("start-") }, "\(state.entries.map(\.id))")
        #expect(state.entries.map(\.id).last == "turn-\(state.entries[0].turnID)")
        #expect(!state.entries.contains { $0.isStreaming })
        let turn = try #require(turns(state).first)
        #expect(turn.status == .completed)
        #expect(turn.completed?.hasDurationMs == true)
        #expect(turn.usage.map(\.model) == ["claude-haiku-5-5"])
        #expect(turn.usage.first?.output == 18)
        // The last usage and the limit windows of the fixture.
        #expect(state.usage.model == "claude-haiku-5-5")
        #expect((state.usage.contextUsed ?? 0) > 0)
        #expect(state.usage.contextWindow == 1_000_000)
        #expect(!state.limitWindows.isEmpty)
        #expect(state.queue.isEmpty && state.approvals.isEmpty)
        // Every stored event came one time, in order.
        #expect(client.seqs[created.chatID] == Array(1...state.lastSeq))
        #expect(client.resets[created.chatID] == 1)

        // The list of the workspace has the chat, with the title that the engine made.
        try await eventually("the list shows the idle chat") {
            let listed = client.work.chats(ofWorkspace: workspaceID)
            return listed.map(\.chatID) == [created.chatID] && listed[0].state == .idle && listed[0].queued == 0
        }
        #expect(client.work.chats(ofWorkspace: workspaceID)[0].title == "Reply with the single word: ready")
        #expect(chat.state.chat.title == "Reply with the single word: ready")
        #expect(client.work.chats(ofWorkspace: PitwallID.make()).isEmpty)

        // A prompt for a chat that does not exist: the error is thrown, and nothing stays in the queue.
        let ghost = ChatModel(chatID: PitwallID.make(), connection: client.connection)
        await #expect(throws: CommandError.self) { try await ghost.send([block("nobody")]) }
        #expect(ghost.state.queue.isEmpty)
        do {
            _ = try await client.connection.readEvents(created.chatID, beforeSeq: 1)
            Issue.record("read_events with before_seq 1 is refused")
        } catch let error as CommandError {
            #expect(error.code == .invalidArgument)
        }
    }
}

@Test @MainActor func a17_anApprovalAppearsAndAnAllowRemovesIt() async throws {
    try await withEngine("allow") { rig in
        let client = try await rig.client()
        let workspaceID = try await client.workspaceID()
        let chatID = try await client.connection.createChat(workspaceID: workspaceID).chatID
        let chat = try await client.watch(chatID)
        try await chat.send([block("Use the Write tool to create the file allowed.txt")])

        try await eventually("the approval waits") { chat.state.approvals.count == 1 && chat.state.sessionState == .requiresAction }
        let approval = chat.state.approvals[0]
        #expect(approval.request.toolName == "Write")
        #expect(!approval.request.title.isEmpty)
        #expect(approval.request.inputJson.contains("allowed.txt"))
        #expect(approval.request.options == [.allowOnce, .deny])
        let waiting = try #require(items(chat.state, .toolCall).first)
        #expect(waiting.itemID == approval.itemID)
        #expect(waiting.status == .awaitingApproval)
        // The update of the tool call had no input: the held one stayed (5.10 rule 1).
        #expect(waiting.inputJson.contains("allowed.txt"))
        try await eventually("the list counts the approval") { client.work.chats(ofWorkspace: workspaceID).first?.pendingApprovals == 1 }

        // "Allow for this session" is not offered (section 8 rule 3).
        do {
            try await client.connection.answerApproval(approval.id, in: chatID, decision: .allowSession)
            Issue.record("allow_session is refused")
        } catch let error as CommandError {
            #expect(error.code == .invalidArgument)
        }
        #expect(chat.state.approvals.count == 1)

        try await client.connection.answerApproval(approval.id, in: chatID, decision: .allowOnce)
        try await eventually("the turn ended") { ended(chat.state, turns: 1) }
        #expect(chat.state.approvals.isEmpty)
        let done = try #require(items(chat.state, .toolCall).first)
        #expect(done.status == .completed)
        #expect(done.name == "Write")
        #expect(done.inputJson == waiting.inputJson)
        #expect(!done.output.isEmpty)
        #expect(items(chat.state, .assistantText).map(\.text) == ["Done."])
        #expect(turns(chat.state).map(\.status) == [.completed])
        // A second answer, as of another device that pressed late, is no error.
        try await client.connection.answerApproval(approval.id, in: chatID, decision: .deny)
        try await eventually("the list counts no approval") { client.work.chats(ofWorkspace: workspaceID).first?.pendingApprovals == 0 }
        #expect(client.seqs[chatID] == Array(1...chat.state.lastSeq))
    }
}

@Test @MainActor func a17_anInterruptEndsTheTurnAndLateClientsHoldTheSameChat() async throws {
    try await withEngine("interrupt") { rig in
        let early = try await rig.client()
        let chatID = try await early.connection.createChat(workspaceID: try await early.workspaceID()).chatID
        let chat = try await early.watch(chatID)
        try await chat.send([block("Count from 1 to 400. One number on each line. No other text.")])
        try await eventually("the answer streams") { streaming(chat.state)?.text.hasPrefix("1\n2\n3\n") == true }

        // A second device comes while the item streams: it gets the text so
        // far in one piece (11.2 rule 5), and then holds what the first holds.
        let late = try await rig.client()
        let lateChat = try await late.watch(chatID)
        try await eventually("the late client has the text so far") {
            streaming(lateChat.state) != nil && streaming(lateChat.state)?.text == streaming(chat.state)?.text
        }
        expectSame(chat.state, lateChat.state, "while the item streams")
        #expect(chat.state.sessionState == .running)

        try await early.connection.interruptChat(chatID)
        try await eventually("the turn ended") { ended(chat.state, turns: 1) }
        #expect(turns(chat.state).map(\.status) == [.interrupted])
        #expect(!chat.state.entries.contains { $0.isStreaming }, "what the agent left is gone")
        #expect(items(chat.state, .assistantText).first?.text.hasPrefix("1\n2\n3\n") == true)
        try await eventually("the late client is current") { lateChat.state.lastSeq == chat.state.lastSeq }
        expectSame(chat.state, lateChat.state, "after the interrupt")
        // With no turn, an interrupt does nothing and is no error.
        try await early.connection.interruptChat(chatID, cancelQueued: true)

        // A third device comes when all is over: the same chat from the stored events alone.
        let last = try await rig.client()
        let lastChat = try await last.watch(chatID)
        try await eventually("the last client is current") { lastChat.state.lastSeq == chat.state.lastSeq }
        expectSame(chat.state, lastChat.state, "for a client that saw no transient event")
        #expect(!lastChat.state.hasOlder)
    }
}

@Test @MainActor func a17_aClientThatWasAwayInATurnMissesNothingAndGetsNothingTwice() async throws {
    try await withEngine("allow", "--loop") { rig in
        let steady = try await rig.client()
        let away = try await rig.client()
        let chatID = try await steady.connection.createChat(workspaceID: try await steady.workspaceID()).chatID
        let (chat, awayChat) = (try await steady.watch(chatID), try await away.watch(chatID))
        try await chat.send([block("Use the Write tool")])
        try await eventually("both see the approval") { chat.state.approvals.count == 1 && awayChat.state.approvals.count == 1 }

        // The second client loses its connection in the middle of the turn.
        await away.dialer.cut(hold: true)
        try await eventually("the connection is down") { away.states.last == .disconnected || away.states.last == .connecting }
        // It sends a prompt all the same: the prompt shows at once, as sending.
        let sending = Task { try await awayChat.send([block("And a second file")]) }
        try await eventually("the prompt shows") { awayChat.state.queue.map(\.state) == [.sending] }

        // The turn goes on without it.
        try await steady.connection.answerApproval(chat.state.approvals[0].id, in: chatID, decision: .allowOnce)
        try await eventually("the turn ended") { ended(chat.state, turns: 1) }
        #expect(awayChat.state.approvals.count == 1, "the client that is away is behind")
        #expect(awayChat.state.queue.map(\.state) == [.sending])
        let behind = awayChat.state.lastSeq
        #expect(behind < chat.state.lastSeq)

        // It comes back: the events that it missed, then its own prompt runs.
        away.dialer.release()
        try await sending.value
        try await eventually("the second turn ended for both") { ended(chat.state, turns: 2) && awayChat.state.lastSeq == chat.state.lastSeq }
        expectSame(chat.state, awayChat.state, "after the reconnect")
        #expect(awayChat.state.queue.isEmpty && awayChat.state.approvals.isEmpty)
        #expect(items(awayChat.state, .userMessage).map(\.blocks) == [[block("Use the Write tool")], [block("And a second file")]])
        // No event twice and none lost: the numbers came as 1, 2, 3 and so
        // on, over the cut. The answer to the second subscribe was not a reset.
        #expect(away.seqs[chatID] == Array(1...awayChat.state.lastSeq))
        #expect(away.resets[chatID] == 1)
        #expect(away.states.filter { $0 == .ready }.count == 2)
        #expect(steady.seqs[chatID] == away.seqs[chatID])
    }
}

@Test @MainActor func a17_aReconnectWhileAnItemStreamsGivesTheSameChat() async throws {
    try await withEngine("interrupt") { rig in
        let steady = try await rig.client()
        let cut = try await rig.client()
        let chatID = try await steady.connection.createChat(workspaceID: try await steady.workspaceID()).chatID
        let (chat, cutChat) = (try await steady.watch(chatID), try await cut.watch(chatID))
        try await chat.send([block("Count from 1 to 400")])
        try await eventually("both hold the text that streams") {
            streaming(chat.state)?.text.hasPrefix("1\n2\n3\n") == true && streaming(cutChat.state)?.text == streaming(chat.state)?.text
        }
        let before = cutChat.state.lastSeq

        // The transport closes, and the connection comes back by itself.
        await cut.dialer.cut(hold: false)
        try await eventually("the connection is ready again") { cut.states.filter { $0 == .ready }.count == 2 }
        // The stored events were not sent again. The item that streams was, from its start.
        #expect(try await steady.connection.updateChat(chatID, title: "Counting").title == "Counting")
        try await eventually("the text is whole again") { streaming(cutChat.state)?.text == streaming(chat.state)?.text }
        #expect(cutChat.state.lastSeq == before)
        expectSame(chat.state, cutChat.state, "after the reconnect, while the item streams")

        try await steady.connection.interruptChat(chatID)
        try await eventually("the turn ended for both") { ended(chat.state, turns: 1) && ended(cutChat.state, turns: 1) }
        expectSame(chat.state, cutChat.state, "after the turn")
        #expect(cut.seqs[chatID] == Array(1...cutChat.state.lastSeq))
        #expect(cut.resets[chatID] == 1)
        try await eventually("the new title reached both") { chat.state.chat.title == "Counting" && cutChat.state.chat.title == "Counting" }
    }
}

@Test @MainActor func a17_pagesOfOlderEventsGiveTheWholeChat() async throws {
    try await withEngine("text", "--loop") { rig in
        let first = try await rig.client()
        let chatID = try await first.connection.createChat(workspaceID: try await first.workspaceID()).chatID
        let whole = try await first.watch(chatID)
        // More turns than a reset sends. The oldest prompts are long, so that
        // they do not fit in one answer of `read_events`.
        let long = 6
        let count = Limits.sessionReplayTurns + long
        for turn in 1...count {
            let text = turn <= long ? "Turn \(turn)\n" + String(repeating: "x", count: 300_000) : "Turn \(turn)"
            try await whole.send([block(text)])
            try await eventually("turn \(turn) ended") { ended(whole.state, turns: turn) }
        }
        #expect(!whole.state.hasOlder)
        #expect(first.seqs[chatID] == Array(1...whole.state.lastSeq))

        // A device that comes now gets the newest turns only.
        let late = try await rig.client()
        let paged = try await late.watch(chatID)
        try await eventually("the late client is current") { paged.state.lastSeq == whole.state.lastSeq }
        #expect(paged.state.hasOlder)
        #expect(turns(paged.state).count == Limits.sessionReplayTurns)
        #expect(items(paged.state, .userMessage).first?.blocks == [block("Turn \(long + 1)")])
        // (The replay agent gives the answer of every turn the same message
        // ID, so the answers of all turns are one item here, in the first
        // turn that a client holds. A real agent makes a new ID each time.)
        let held = items(paged.state, .userMessage)
        #expect(Array(items(whole.state, .userMessage).suffix(held.count)) == held)

        // Page by page, to the first event.
        var pages = 0
        while paged.state.hasOlder {
            let before = paged.state.oldestSeq
            try await paged.loadOlder()
            #expect(paged.state.oldestSeq < before, "each page goes further back")
            #expect(Array(items(paged.state, .userMessage).suffix(held.count)) == held, "the rows that were there stay where they are")
            pages += 1
        }
        #expect(pages >= 3, "the long prompts do not fit in one page: \(pages)")
        expectSame(whole.state, paged.state, "the pages and the whole read")
        #expect(turns(paged.state).count == count)
        // Nothing is older: a call does nothing.
        try await paged.loadOlder()
        expectSame(whole.state, paged.state, "after a call with nothing older")
    }
}

@Test @MainActor func a17_theOtherCommandsOfAChatReachTheEngine() async throws {
    try await withEngine("allow") { rig in
        let client = try await rig.client()
        let workspaceID = try await client.workspaceID()
        let chatID = try await client.connection.createChat(workspaceID: workspaceID).chatID
        let chat = try await client.watch(chatID)
        #expect(try await client.connection.updateChat(chatID, title: "Named by hand").title == "Named by hand")
        try await eventually("the title is in the list and in the store") {
            client.work.chats(ofWorkspace: workspaceID).first?.title == "Named by hand" && chat.state.chat.title == "Named by hand"
        }

        try await chat.send([block("Use the Write tool")])
        try await eventually("the approval waits") { chat.state.approvals.count == 1 }
        // A prompt that comes while a turn runs waits in the queue.
        let queued = try await client.connection.sendPrompt([block("Then say done")], to: chatID)
        #expect(queued.state == .accepted)
        try await eventually("the prompt is in the queue") { chat.state.queue.map(\.id) == [queued.promptID] }
        #expect(chat.state.queue[0] == ChatQueuedPrompt(id: queued.promptID, blocks: [block("Then say done")], cut: false, state: .accepted))
        try await eventually("the list counts the prompt") { client.work.chats(ofWorkspace: workspaceID).first?.queued == 1 }
        // The same ID again changes nothing.
        #expect(try await client.connection.sendPrompt([block("Then say done")], to: chatID, promptID: queued.promptID).state == .accepted)
        #expect(chat.state.queue.count == 1)

        try await client.connection.cancelPrompt(queued.promptID, in: chatID)
        try await eventually("the cancelled prompt left the queue") { chat.state.queue.isEmpty }
        // The first prompt is delivered: it cannot be cancelled.
        let delivered = String(try #require(items(chat.state, .userMessage).first).itemID.dropFirst("prompt-".count))
        do {
            try await client.connection.cancelPrompt(delivered, in: chatID)
            Issue.record("a delivered prompt is not cancelled")
        } catch let error as CommandError {
            #expect(error.code == .failedPrecondition)
        }

        // The process stops under the approval: the card goes, the turn failed.
        try await client.connection.stopChat(chatID)
        try await eventually("the chat exited") { chat.state.sessionState == .exited }
        #expect(chat.state.approvals.isEmpty)
        #expect(turns(chat.state).map(\.status) == [.failed])
        #expect(turns(chat.state).first?.completed?.errorCategory == "process_exit")
        #expect(items(chat.state, .toolCall).map(\.status) == [.cancelled])
        // With an empty queue a retry starts nothing.
        try await client.connection.retryChat(chatID)
        #expect(chat.state.sessionState == .exited)

        // A plain folder has no checkpoints.
        #expect(try await client.connection.listCheckpoints(workspaceID: workspaceID).isEmpty)
        do {
            _ = try await client.connection.restoreCheckpoint(workspaceID: workspaceID, n: 1, chatID: chatID)
            Issue.record("a folder has no checkpoint to restore")
        } catch let error as CommandError {
            #expect(error.code == .failedPrecondition)
        }
        #expect(client.seqs[chatID] == Array(1...chat.state.lastSeq))
        #expect(client.failures.isEmpty)
    }
}

// The apps take every model list from the host (25 Nov 2026). The fixtures answer with `AgentSamples.claudeModels`:
// it must be the engine's own list, for a Claude chat and for the entry before any chat.
@Test @MainActor func dyn_theFixturesClaudeListIsTheEngines() async throws {
    try await withEngine("text") { rig in
        let client = try await rig.client()
        let workspaceID = try await client.workspaceID()
        let created = try await client.connection.createChat(workspaceID: workspaceID)
        #expect(created.capabilities.contains("model_list"), "every Claude chat lists its models")
        let ofChat = try await client.connection.listModels(created.chatID)
        let ofEntry = try await client.connection.listModels(agentID: "claude")
        for list in [ofChat, ofEntry] {
            #expect(list.models == AgentSamples.claudeModels.models)
        }
        #expect(ofChat.efforts == AgentSamples.claudeModels.efforts)
        await #expect(throws: CommandError.self) { _ = try await client.connection.listModels(agentID: "no-such-agent") }
    }
}
