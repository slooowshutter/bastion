import Foundation
import Testing

@testable import PitwallKit

// Tests of card A35 (lead): what the wiring of part 6 adds to PitwallKit.
// The `git:` stream in the connection, the ports of the `host` stream, and
// the commands of part 6, against a scripted host.

private let workspaceID = "5b1c8d2e-7f3a-4c4d-9e5f-0a1b2c3d4e5f"
private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory: the handshake, the pings, the `host` stream, and what
/// the test set as the answer of each command.
private actor GitHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private(set) var subscribes: [PWSubscribe] = []
    private(set) var unsubscribes: [UInt32] = []
    private(set) var commands: [PWCommand] = []
    private var answer: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { _ in nil }

    func set(answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?) { self.answer = answer }

    func accept() -> Int {
        newest += 1
        links[newest] = Link()
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    func cut() { cut(newest) }

    func send(_ message: PWHostMessage) {
        guard links[newest]?.open == true, let frame = try? FrameCodec.encode(message) else { return }
        push(newest, frame)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 1
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else {
                subscribes.append(subscribe)
                return
            }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .unsubscribe(let unsubscribe):
            unsubscribes.append(unsubscribe.handle)
            return
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer(command) ?? .done(PWDone())
        case .pairRequest, .keyProof, .pairCancel, .talkAudio, .speedEcho, nil:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct GitDialer: TransportDialer {
    let host: GitHost
    func dial() async throws -> any Transport { GitTransport(host: host, link: await host.accept()) }
}

private struct GitTransport: Transport {
    let host: GitHost
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private func until(_ what: String, _ done: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !(await done()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 10 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// Collects the events of the `git:` streams of a connection.
private actor GitLog {
    private(set) var events: [GitStreamEvent] = []
    func add(_ event: GitStreamEvent) { events.append(event) }

    var states: [PWGitState] {
        events.compactMap { if case .state(_, let state) = $0 { state } else { nil } }
    }
}

private func ready(_ host: GitHost) async throws -> (Connection, GitLog, Task<Void, Never>) {
    let connection = Connection(dialer: GitDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    let log = GitLog()
    let reader = Task {
        for await event in connection.gitEvents { await log.add(event) }
    }
    await connection.start()
    return (connection, log, reader)
}

@Test func a35_theGitStreamIsSubscribedGivesItsStatesAndComesBackAfterACut() async throws {
    let host = GitHost()
    let (connection, log, reader) = try await ready(host)
    defer { reader.cancel() }
    await connection.watchGit(workspaceID)
    await connection.watchGit(workspaceID)
    try await until("the subscribe") { await host.subscribes.count == 1 }
    let first = await host.subscribes[0]
    #expect(first.stream == "git:\(workspaceID)" && !first.hasPosition, "a git: stream has no position")

    // The reset and then each event give the state, whole.
    var message = PWHostMessage()
    message.resumeReset.handle = first.handle
    message.resumeReset.git.state.branch = "one"
    message.resumeReset.git.state.unpushed = 2
    await host.send(message)
    message = PWHostMessage()
    message.gitEvent.handle = first.handle
    message.gitEvent.seq = 1
    message.gitEvent.state.branch = "one"
    message.gitEvent.state.behind = 3
    message.gitEvent.state.pullRequest.number = 412
    await host.send(message)
    // An event on a handle that is not of this stream is dropped.
    message.gitEvent.handle = first.handle + 40
    message.gitEvent.state.branch = "other"
    await host.send(message)
    try await until("two states") { await log.states.count == 2 }
    let states = await log.states
    #expect(states[0].unpushed == 2 && states[1].behind == 3 && states[1].pullRequest.number == 412)
    if case .state(let id, _) = await log.events[0] { #expect(id == workspaceID) }

    // After a cut the stream is subscribed again, on a new handle.
    await host.cut()
    try await until("the second subscribe") { await host.subscribes.count == 2 }
    let second = await host.subscribes[1]
    #expect(second.stream == first.stream)
    message = PWHostMessage()
    message.gitEvent.handle = second.handle
    message.gitEvent.state.branch = "after"
    await host.send(message)
    try await until("the state after the cut") { await log.states.last?.branch == "after" }
    try await Task.sleep(for: .milliseconds(50))
    #expect(await log.states.count == 3, "the event on the wrong handle never came")

    // The host ends the stream (a workspace that is not ready): the app is told, and it is not watched.
    var ended = PWHostMessage()
    ended.streamError.handle = second.handle
    ended.streamError.ended = true
    ended.streamError.error.code = .failedPrecondition
    ended.streamError.error.message = "this workspace has no worktree"
    await host.send(ended)
    try await until("the end of the stream") { await log.events.count == 4 }
    if case .ended(let id, let code, let text) = await log.events[3] {
        #expect(id == workspaceID && code == .failedPrecondition && text == "this workspace has no worktree")
    } else {
        Issue.record("no end")
    }
    // Watched again, then let go: one unsubscribe for its handle.
    await connection.watchGit(workspaceID)
    try await until("the third subscribe") { await host.subscribes.count == 3 }
    await connection.unwatchGit(workspaceID)
    let third = await host.subscribes[2].handle
    try await until("the unsubscribe") { await host.unsubscribes.contains(third) }
    await connection.stop()
}

@Test func a35_thePortsOfTheHostStream() {
    func port(_ number: UInt32, _ command: String = "") -> PWListeningPort {
        var port = PWListeningPort()
        port.port = number
        port.command = command
        return port
    }
    func ports(_ id: String, _ list: [PWListeningPort]) -> PWWorkspacePorts {
        var ports = PWWorkspacePorts()
        ports.workspaceID = id
        ports.ports = list
        return ports
    }
    var state = PortsState()
    var snapshot = PWHostMessage()
    snapshot.resumeReset.host.snapshot.ports = [ports("w1", [port(5173, "vite"), port(3000, "node"), port(3000, "twice")]), ports("w2", [port(8080)])]
    #expect(PortsStore.reduce(&state, snapshot))
    #expect(state.byWorkspace["w1"]?.map(\.port) == [3000, 5173] && state.byWorkspace["w1"]?.first?.command == "node", "the lowest first, each port once")
    #expect(state.byWorkspace["w2"]?.map(\.port) == [8080])

    var event = PWHostMessage()
    event.hostEvent.event = .workspacePorts(ports("w1", [port(4000), port(70_000), port(0)]))
    #expect(PortsStore.reduce(&state, event))
    #expect(state.byWorkspace["w1"]?.map(\.port) == [4000], "a number that is no TCP port is dropped")
    #expect(!PortsStore.reduce(&state, event), "the same list again changes nothing")
    event.hostEvent.event = .workspacePorts(ports("w1", []))
    #expect(PortsStore.reduce(&state, event) && state.byWorkspace["w1"] == nil)
    var removed = PWRemoved()
    removed.id = "w2"
    event.hostEvent.event = .workspaceRemoved(removed)
    #expect(PortsStore.reduce(&state, event) && state.byWorkspace.isEmpty)
    // A new snapshot replaces everything.
    state.byWorkspace["old"] = [port(1)]
    snapshot.resumeReset.host.snapshot.ports = []
    PortsStore.reduce(&state, snapshot)
    #expect(state.byWorkspace.isEmpty)
}

@Test func a35_theCommandsOfPartSix() async throws {
    let host = GitHost()
    await host.set(answer: { command in
        switch command.body {
        case .listFiles(let list):
            var page = PWFileList()
            var entry = PWFileEntry()
            entry.path = list.after.isEmpty ? "a" : "b"
            entry.git = list.after.isEmpty ? .untracked : .ignored
            entry.kind = list.after.isEmpty ? .file : .link
            page.entries = [entry]
            page.more = list.after.isEmpty
            page.cut = !list.after.isEmpty
            page.skippedNames = 2
            return .files(page)
        case .pushBranch(let push):
            if push.force { return nil }
            var error = PWError()
            error.code = .failedPrecondition
            error.message = "origin has commits that this branch does not have"
            return .error(error)
        case .createPullRequest:
            var pullRequest = PWPullRequest()
            pullRequest.number = 5
            return .pullRequest(pullRequest)
        case .updateChat(let update):
            var chat = PWChat()
            chat.account = update.account
            return .chat(chat)
        case .limitHistory(let history):
            var samples = PWLimitSamples()
            var sample = PWLimitSample()
            sample.tsMs = history.fromMs + 10
            sample.window = "five_hour"
            sample.standardWindow = "session"
            sample.usedPercent = 40
            samples.samples = [sample]
            samples.cut = history.fromMs < 100
            return .limitSamples(samples)
        case .usageQuery:
            var report = PWUsageReport()
            var row = PWUsageRow()
            row.keys = ["2026-11-12"]
            row.output.value = 9
            row.output.reported = 1
            row.inputNew.value = 0
            report.rows = [row]
            return .usageReport(report)
        default: return nil
        }
    })
    let (connection, _, reader) = try await ready(host)
    defer { reader.cancel() }

    // `list_files`: every page, asked again with the last path.
    let listing = try await connection.listFiles(workspaceID: workspaceID)
    #expect(listing.items == [FileItem(path: "a", state: .untracked), FileItem(path: "b", kind: .link, state: .ignored)])
    #expect(listing.cut && listing.skippedNames == 4 && listing.uncommitted == 1)
    let lists = await host.commands.compactMap { if case .listFiles(let list)? = $0.body { list } else { nil } }
    #expect(lists.map(\.after) == ["", "a"])

    // `push_branch`: the error of the host with its code, and `done` as no pull request.
    await #expect(throws: CommandError(code: .failedPrecondition, message: "origin has commits that this branch does not have")) {
        try await connection.pushBranch(workspaceID: workspaceID, force: false)
    }
    #expect(try await connection.pushBranch(workspaceID: workspaceID, force: true) == nil)
    #expect(try await connection.createPullRequest(workspaceID: workspaceID, title: "t", body: "b", draft: true)?.number == 5)
    let create = await host.commands.compactMap { if case .createPullRequest(let create)? = $0.body { create } else { nil } }
    #expect(create.first?.title == "t" && create.first?.body == "b" && create.first?.draft == true)

    // `update_chat` with the account only.
    #expect(try await connection.updateChat("c1", account: "b").account == "b")
    let update = await host.commands.compactMap { if case .updateChat(let update)? = $0.body { update } else { nil } }
    #expect(update.first?.hasAccount == true && update.first?.hasTitle == false && update.first?.account == "b")

    // `limit_history`: asked again from the last time + 1 while it is cut.
    let samples = try await connection.limitHistory(fromMs: 0, toMs: 1000)
    #expect(samples.samples.map(\.tsMs) == [10, 21, 32, 43, 54, 65, 76, 87] && samples.cut, "at most eight pages")
    let asked = await host.commands.compactMap { if case .limitHistory(let history)? = $0.body { history.fromMs } else { nil } }
    #expect(asked.prefix(3) == [0, 11, 22])
    #expect(LimitPoint(samples.samples[0]) == LimitPoint(tsMs: 10, account: "", window: "session", usedPercent: 40, trigger: ""))

    // `usage_query`: the keys of the schema, and a bucket that no row reported is not a zero.
    let report = try await connection.usageQuery(fromMs: 1, toMs: 2, groupBy: [.day, .model], utcOffsetMinutes: 60)
    let query = await host.commands.compactMap { if case .usageQuery(let query)? = $0.body { query } else { nil } }
    #expect(query.first?.groupBy == [.day, .model] && query.first?.utcOffsetMinutes == 60)
    let value = UsageRowValue(report.rows[0])
    #expect(value.output == 9 && value.inputNew == nil && value.keys == ["2026-11-12"])
    await connection.stop()
}

// Round 3: archive, restore and delete.

@Test func a35_aFileWhoseBytesGitWouldChangeHasItsOwnReason() {
    // CONTRACTS-6.md decision 37.
    #expect(LostReason.changedBytes.text == "Git would change its bytes")
    func lost(_ why: PWLostWhy) -> PWLostFile {
        var lost = PWLostFile()
        lost.path = "export.csv"
        lost.bytes = 10
        lost.why = why
        return lost
    }
    #expect(LostEntry(lost(.changedBytes)) == LostEntry(path: "export.csv", bytes: 10, reason: .changedBytes))
    #expect(PWLostWhy.changedBytes.rawValue == 5)
    #expect(LostEntry(lost(.tooLarge)).reason == .tooLarge && LostEntry(lost(.changedCopy)).reason == .changedCopy)
    #expect(LostEntry(lost(.nestedRepo)).reason == .nestedRepo && LostEntry(lost(.ignored)).reason == .ignored)
    // The entry that stands for the rest keeps its count.
    var rest = lost(.unspecified)
    rest.path = ArchivePlan.restPath
    rest.count = 12
    #expect(LostEntry(rest) == LostEntry(path: "…", bytes: 10, reason: .ignored, count: 12))
    // It is chosen for as any file: all three choices.
    #expect(ArchivePlan(entries: [LostEntry(lost(.changedBytes))]).allowed(for: "export.csv") == [.moveToShared, .keep, .delete])
}

@Test func a35_theCommandsOfTheArchive() async throws {
    let host = GitHost()
    await host.set(answer: { command in
        switch command.body {
        case .previewArchive:
            var preview = PWArchivePreview()
            var lost = PWLostFile()
            lost.path = "big.bin"
            lost.why = .tooLarge
            preview.lost = [lost]
            preview.runningChats = ["c1"]
            return .archivePreview(preview)
        case .archiveWorkspace(let archive):
            var workspace = PWWorkspace()
            workspace.workspaceID = archive.workspaceID
            workspace.state = .archived
            return .workspace(workspace)
        case .restoreWorkspace(let restore):
            var workspace = PWWorkspace()
            workspace.workspaceID = restore.workspaceID
            workspace.state = .ready
            return .workspace(workspace)
        default: return nil
        }
    })
    let (connection, _, reader) = try await ready(host)
    defer { reader.cancel() }
    let preview = try await connection.previewArchive(workspaceID: workspaceID)
    #expect(preview.lost.map(\.path) == ["big.bin"] && preview.runningChats == ["c1"])
    let choices = [ChosenEntry(path: "big.bin", choice: .keep), ChosenEntry(path: "data/", choice: .moveToShared), ChosenEntry(path: "x.log", choice: .delete)]
    #expect(try await connection.archiveWorkspace(workspaceID: workspaceID, choices: choices).state == .archived)
    #expect(try await connection.archiveWorkspace(workspaceID: workspaceID, choices: choices).state == .archived)
    #expect(try await connection.restoreWorkspace(workspaceID: workspaceID).state == .ready)
    try await connection.deleteWorkspace(workspaceID: workspaceID, name: "caracas")
    let sent = await host.commands
    let archives = sent.compactMap { command -> PWArchiveWorkspace? in if case .archiveWorkspace(let archive)? = command.body { archive } else { nil } }
    #expect(archives[0].workspaceID == workspaceID && archives[0].choices.map(\.path) == ["big.bin", "data/", "x.log"])
    #expect(archives[0].choices.map(\.choice) == [.keep, .moveToShared, .delete])
    // Decision 33: a resend is a new command, with a new `command_id`.
    let ids = sent.filter { if case .archiveWorkspace? = $0.body { true } else { false } }.map(\.commandID)
    #expect(ids.count == 2 && ids[0] != ids[1])
    let deletes = sent.compactMap { command -> PWDeleteWorkspace? in if case .deleteWorkspace(let delete)? = command.body { delete } else { nil } }
    #expect(deletes.count == 1 && deletes[0].workspaceID == workspaceID && deletes[0].name == "caracas")
    await connection.stop()
}
