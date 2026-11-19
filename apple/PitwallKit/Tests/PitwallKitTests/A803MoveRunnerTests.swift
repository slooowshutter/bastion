import Foundation
import Testing
import os

@testable import PitwallKit

// Acceptance tests of card A803: `MoveRunner`, the path of a move through
// the app (CONTRACTS-8.md 7.1, 7.6, 7.9, section 9). The two hosts are
// scripted here: each answers the commands of a move as 7.6 to 7.9 say, and
// writes every call into one journal, so a test sees the order across both
// hosts. The runner is the thing tested; the hosts are test support. Each
// test first calls a function of A803, so before the card it stops at
// `notBuilt("A803")`.

private let a803Workspace = "11111111-2222-4333-8444-555555555555"
private let a803Move = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
private let a803TargetHost = "99999999-8888-4777-8666-555555555555"
private let a803Marker = "CHUNK-BYTES-NEVER-LOGGED"

private let a803Damaged = "a file of the package was damaged on the way: it is sent again"
private let a803Finished = "the move finished on this host"
private let a803PastPoint = "the move is past the point where it can be cancelled on this host: finish it, or remove the half-made copy"

private func a803Plan() -> MovePlan {
    MovePlan(workspaceID: a803Workspace, targetHostID: a803TargetHost, targetName: "build-box", organizationID: "org-1")
}

/// The bytes of a file of the package: `count` bytes with the marker in them.
private func a803Bytes(_ count: Int, seed: UInt8) -> Data {
    var data = Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) })
    let marker = Data(a803Marker.utf8)
    if count > marker.count + 10 { data.replaceSubrange(10..<(10 + marker.count), with: marker) }
    return data
}

/// The four files of the test package, one of them several chunks long.
private func a803Files() -> [(name: String, data: Data)] {
    [
        ("repo.bundle", a803Bytes(2_500, seed: 1)),
        ("worktree.pack", a803Bytes(3_700, seed: 2)),
        ("chats.pack", a803Bytes(900, seed: 3)),
        ("rows.json", a803Bytes(120, seed: 4)),
    ]
}

private struct A803Cut: Error {}

/// Every call of both hosts, in order: "source read worktree.pack 1000",
/// "target write worktree.pack 1000 1000".
private actor A803Journal {
    private(set) var calls: [String] = []
    func add(_ call: String) { calls.append(call) }
}

/// A source: it answers the preview and the prepare with the manifest of
/// its files, gives chunks of at most `chunk` bytes, and can hold its reads.
private actor A803Source: MoveHost {
    let journal: A803Journal
    let files: [(name: String, data: Data)]
    private let chunk: Int
    private var queued: [String] = []
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private(set) var state: PWWorkspaceState = .ready

    init(journal: A803Journal, files: [(name: String, data: Data)] = a803Files(), chunk: Int = 1_000) {
        self.journal = journal
        self.files = files
        self.chunk = chunk
    }

    func setQueued(_ chats: [String]) { queued = chats }
    func hold() { holding = true }
    func release() {
        holding = false
        for waiter in held { waiter.resume() }
        held = []
    }

    var manifest: PWMoveManifest {
        var manifest = head
        manifest.moveID = a803Move
        manifest.checkpointN = 4
        manifest.checkpointMax = 4
        manifest.checkpointCommit = String(repeating: "c", count: 40)
        manifest.headCommit = String(repeating: "d", count: 40)
        manifest.files = files.map { file in
            var entry = PWMoveFile()
            entry.name = file.name
            entry.bytes = UInt64(file.data.count)
            entry.sha256 = String(repeating: "0", count: 64)
            return entry
        }
        manifest.bytes = UInt64(files.reduce(0) { $0 + $1.data.count })
        return manifest
    }

    private var head: PWMoveManifest {
        var head = PWMoveManifest()
        head.version = 1
        head.workspaceID = a803Workspace
        head.sourceHostID = "77777777-6666-4555-8444-333333333333"
        head.name = "tie-break"
        head.branch = "bern/tie-break"
        head.projectName = "fitfight"
        head.baseBranch = "main"
        head.organizationID = "org-1"
        head.bytes = 7_220
        return head
    }

    func previewMove(workspaceID: String) async throws -> PWMovePreview {
        await journal.add("source preview")
        var preview = PWMovePreview()
        preview.bytes = head.bytes
        preview.queuedChats = queued
        preview.head = head
        return preview
    }

    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> PWMoveManifest {
        await journal.add("source prepare \(targetHostID)")
        // As an engine: a workspace that is not here is not found.
        guard workspaceID == a803Workspace else { throw CommandError(code: .notFound, message: "no workspace \(workspaceID)") }
        state = .moving
        return manifest
    }

    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> PWMoveChunk {
        await journal.add("source read \(file) \(offset)")
        if holding { await withCheckedContinuation { held.append($0) } }
        guard let data = files.first(where: { $0.name == file })?.data else {
            throw CommandError(code: .notFound, message: "no such file in this move")
        }
        var answer = PWMoveChunk()
        answer.file = file
        answer.offset = offset
        let start = Int(min(offset, UInt64(data.count)))
        answer.data = data.subdata(in: start..<min(data.count, start + chunk))
        return answer
    }

    func moveOutFinish(moveID: String) async throws -> PWWorkspace {
        await journal.add("source finish")
        state = .moved
        var workspace = PWWorkspace()
        workspace.workspaceID = a803Workspace
        workspace.state = .moved
        return workspace
    }

    func moveCancel(moveID: String) async throws {
        await journal.add("source cancel")
        state = .ready
    }

    func moveInBegin(manifest: PWMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> PWMoveInStatus {
        throw CommandError(code: .internal, message: "the source got a command of a target")
    }

    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> PWMoveWritten {
        throw CommandError(code: .internal, message: "the source got a command of a target")
    }

    func moveInFinish(moveID: String) async throws -> PWWorkspace {
        throw CommandError(code: .internal, message: "the source got a command of a target")
    }
}

/// A target: it checks, opens the move, keeps what is written, and can be
/// told what it knows of the move, what it lacks, that a file arrives
/// damaged once, or that it cannot be reached.
private actor A803Target: MoveHost {
    let journal: A803Journal
    private var lacks: [PWMoveLack] = []
    private var known: PWMoveState = .unspecified
    private(set) var received: [String: Data] = [:]
    private var damaged: String?
    private var finishState: PWWorkspaceState = .ready
    private var reachable = true
    private var cancelRefusal: CommandError?
    private(set) var cancelled = false

    init(journal: A803Journal) {
        self.journal = journal
    }

    func setLacks(_ kinds: [PWMoveLackKind]) {
        lacks = kinds.map { kind in
            var lack = PWMoveLack()
            lack.kind = kind
            lack.text = "lack \(kind)"
            return lack
        }
    }
    func setKnown(_ state: PWMoveState, received: [String: Data] = [:]) {
        known = state
        self.received = received
    }
    func setDamaged(_ file: String) { damaged = file }
    func setFinishState(_ state: PWWorkspaceState) { finishState = state }
    func setReachable(_ value: Bool) { reachable = value }
    func setCancelRefusal(_ error: CommandError?) { cancelRefusal = error }

    func moveInBegin(manifest: PWMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> PWMoveInStatus {
        guard reachable else { throw A803Cut() }
        await journal.add(checkOnly ? "target check" : "target begin")
        var status = PWMoveInStatus()
        status.freeBytes = 50_000_000_000
        let files = manifest.files.map { file in
            var entry = PWMoveFileStatus()
            entry.name = file.name
            entry.received = UInt64(received[file.name]?.count ?? 0)
            return entry
        }
        if known != .unspecified, !checkOnly {
            status.moveID = manifest.moveID
            status.state = known
            status.files = files
            return status
        }
        status.lacks = lacks
        guard !checkOnly, lacks.isEmpty else { return status }
        known = .open
        status.moveID = manifest.moveID
        status.files = files
        return status
    }

    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> PWMoveWritten {
        guard reachable else { throw A803Cut() }
        await journal.add("target write \(file) \(offset) \(data.count)")
        var have = received[file] ?? Data()
        var answer = PWMoveWritten()
        answer.file = file
        if offset == UInt64(have.count) {
            have.append(data)
            received[file] = have
            answer.written = true
        }
        answer.received = UInt64(have.count)
        return answer
    }

    func moveInFinish(moveID: String) async throws -> PWWorkspace {
        guard reachable else { throw A803Cut() }
        await journal.add("target finish")
        if let file = damaged {
            damaged = nil
            received[file] = Data()
            throw CommandError(code: .failedPrecondition, message: a803Damaged)
        }
        known = .finished
        var workspace = PWWorkspace()
        workspace.workspaceID = a803Workspace
        workspace.state = finishState
        return workspace
    }

    func moveCancel(moveID: String) async throws {
        guard reachable else { throw A803Cut() }
        await journal.add("target cancel")
        if let cancelRefusal { throw cancelRefusal }
        cancelled = true
        known = .cancelled
    }

    func previewMove(workspaceID: String) async throws -> PWMovePreview {
        throw CommandError(code: .internal, message: "the target got a command of a source")
    }

    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> PWMoveManifest {
        throw CommandError(code: .internal, message: "the target got a command of a source")
    }

    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> PWMoveChunk {
        throw CommandError(code: .internal, message: "the target got a command of a source")
    }

    func moveOutFinish(moveID: String) async throws -> PWWorkspace {
        throw CommandError(code: .internal, message: "the target got a command of a source")
    }
}

/// What a test collects from the closures of the runner.
private final class A803Seen: Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (log: [String](), progress: [MoveProgress]()))
    var log: [String] { lock.withLock { $0.log } }
    var progress: [MoveProgress] { lock.withLock { $0.progress } }
    var logger: @Sendable (String) -> Void { { line in self.lock.withLock { $0.log.append(line) } } }
    var progresser: @Sendable (MoveProgress) -> Void { { value in self.lock.withLock { $0.progress.append(value) } } }
}

/// Waits until `condition` holds, at most ten seconds, looking every 5 ms.
private func a803Until(_ what: String, _ condition: () async -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(10)
    while !(await condition()) {
        guard ContinuousClock.now < end else {
            Issue.record("never: \(what)")
            return
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private func a803Bench() -> (journal: A803Journal, source: A803Source, target: A803Target, seen: A803Seen, runner: MoveRunner) {
    let journal = A803Journal()
    let seen = A803Seen()
    return (journal, A803Source(journal: journal), A803Target(journal: journal), seen, MoveRunner(log: seen.logger))
}

@Test func a803_canMove() {
    var check = MoveCheck(preview: PWMovePreview(), status: PWMoveInStatus())
    #expect(check.canMove)
    var lack = PWMoveLack()
    lack.kind = .disk
    check.status.lacks = [lack]
    #expect(!check.canMove, "a lack")
    check.status.lacks = []
    check.preview.queuedChats = ["chat-1"]
    #expect(!check.canMove, "a queued chat")
}

@Test func a803_fullPath() async throws {
    let bench = a803Bench()
    let outcome = try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: bench.seen.progresser)
    #expect(outcome == .moved)
    // Every byte arrived, file by file.
    let received = await bench.target.received
    for file in a803Files() {
        #expect(received[file.name] == file.data, "\(file.name)")
    }
    #expect(await bench.source.state == .moved)
    let calls = await bench.journal.calls
    // 7.1, in this order: the look, the prepare, the begin, the bytes in the order of the manifest, the two finishes.
    #expect(Array(calls.prefix(4)) == ["source preview", "target check", "source prepare \(a803TargetHost)", "target begin"])
    #expect(Array(calls.suffix(2)) == ["target finish", "source finish"])
    let order = calls.filter { $0.hasPrefix("source read") }.map { $0.split(separator: " ")[2] }
    #expect(order.first == "repo.bundle" && order.last == "rows.json")
    #expect(Array(Set(order)).count == 4)
    #expect(calls.filter { $0 == "source read worktree.pack 1000" }.count == 1, "a file of several chunks")
    // The bar: the last value holds the whole package.
    let last = try #require(bench.seen.progress.last)
    #expect(last.total == 7_220 && last.sent == 7_220 && last.moveID == a803Move)
    #expect(bench.seen.progress.contains { $0.phase == .carrying } && bench.seen.progress.contains { $0.phase == .finishing })
    #expect(await bench.runner.running == nil, "nothing runs after the end")
    #expect(await bench.runner.openedMoves.contains(a803Move))
}

@Test func a803_readsNextAfterWrite() async throws {
    let bench = a803Bench()
    _ = try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in })
    let carried = await bench.journal.calls.filter { $0.hasPrefix("source read") || $0.hasPrefix("target write") }
    #expect(!carried.isEmpty)
    // A read, then the write of its bytes at the same offset, then the next read: never two reads in a row.
    for (index, call) in carried.enumerated() {
        let parts = call.split(separator: " ")
        if index % 2 == 0 {
            #expect(parts[1] == "read", "\(index): \(call)")
        } else {
            let read = carried[index - 1].split(separator: " ")
            #expect(parts[1] == "write" && parts[2] == read[2] && parts[3] == read[3], "\(index): \(call) after \(carried[index - 1])")
        }
    }
    // The empty chunk at the end is never asked for: the manifest gives each size.
    let files = a803Files()
    for file in files {
        #expect(!carried.contains("source read \(file.name) \(file.data.count)"), "\(file.name)")
    }
}

@Test func a803_goesOnFromReceived() async throws {
    let bench = a803Bench()
    let files = a803Files()
    // The source is prepared already; the target holds the bundle and a part of the worktree pack.
    await bench.target.setKnown(.open, received: ["repo.bundle": files[0].data, "worktree.pack": files[1].data.prefix(1_500)])
    let outcome = try await bench.runner.goOn(a803Plan(), source: bench.source, target: bench.target, progress: { _ in })
    #expect(outcome == .moved)
    let calls = await bench.journal.calls
    #expect(Array(calls.prefix(2)) == ["source prepare \(a803TargetHost)", "target begin"], "go on: the manifest again, then the target says where it stands")
    let reads = calls.filter { $0.hasPrefix("source read") }
    #expect(!reads.contains { $0.hasPrefix("source read repo.bundle") }, "the whole bundle is there")
    #expect(reads.first == "source read worktree.pack 1500")
    #expect(await bench.target.received["worktree.pack"] == files[1].data)
}

@Test func a803_goOnByState() async throws {
    // FINISHING: move_in_finish again, then the source.
    var bench = a803Bench()
    await bench.target.setKnown(.finishing, received: Dictionary(uniqueKeysWithValues: a803Files().map { ($0.name, $0.data) }))
    #expect(try await bench.runner.goOn(a803Plan(), source: bench.source, target: bench.target, progress: { _ in }) == .moved)
    var calls = await bench.journal.calls
    #expect(calls == ["source prepare \(a803TargetHost)", "target begin", "target finish", "source finish"], "\(calls)")

    // FINISHED: only the source.
    bench = a803Bench()
    await bench.target.setKnown(.finished)
    #expect(try await bench.runner.goOn(a803Plan(), source: bench.source, target: bench.target, progress: { _ in }) == .moved)
    calls = await bench.journal.calls
    #expect(calls == ["source prepare \(a803TargetHost)", "target begin", "source finish"], "\(calls)")

    // CANCELLED: the source is cancelled too.
    bench = a803Bench()
    await bench.target.setKnown(.cancelled)
    #expect(try await bench.runner.goOn(a803Plan(), source: bench.source, target: bench.target, progress: { _ in }) == .cancelled)
    calls = await bench.journal.calls
    #expect(calls == ["source prepare \(a803TargetHost)", "target begin", "source cancel"], "\(calls)")
    #expect(await bench.source.state == .ready)
}

@Test func a803_lacksStopBeforePrepare() async throws {
    var bench = a803Bench()
    await bench.target.setLacks([.disk, .account])
    await #expect(throws: MoveRunnerError.self) {
        try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in })
    }
    do {
        _ = try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in })
    } catch let error as MoveRunnerError {
        guard case .lacks(let lacks) = error else {
            Issue.record("not the lacks: \(error)")
            return
        }
        #expect(lacks.map(\.kind) == [.disk, .account])
    }
    var calls = await bench.journal.calls
    #expect(!calls.contains { $0.hasPrefix("source prepare") }, "\(calls)")
    #expect(await bench.source.state == .ready)

    // A queued chat on the source: nothing is prepared either.
    bench = a803Bench()
    await bench.source.setQueued(["chat-1"])
    do {
        _ = try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in })
        Issue.record("a queued chat moved")
    } catch let error as MoveRunnerError {
        #expect(error == .queued(["chat-1"]))
    }
    calls = await bench.journal.calls
    #expect(!calls.contains { $0.hasPrefix("source prepare") }, "\(calls)")
}

@Test func a803_cancelTargetFirst() async throws {
    var bench = a803Bench()
    #expect(try await bench.runner.cancel(moveID: a803Move, workspaceID: a803Workspace, source: bench.source, target: bench.target, targetName: "build-box") == .cancelled)
    var calls = await bench.journal.calls
    #expect(calls == ["target cancel", "source cancel"], "\(calls)")

    // The target refuses: past its point of no cancel. The source keeps its move.
    bench = a803Bench()
    await bench.target.setKnown(.finishing)
    await bench.target.setCancelRefusal(CommandError(code: .failedPrecondition, message: a803PastPoint))
    await #expect(throws: CommandError(code: .failedPrecondition, message: a803PastPoint)) {
        try await bench.runner.cancel(moveID: a803Move, workspaceID: a803Workspace, source: bench.source, target: bench.target, targetName: "build-box")
    }
    calls = await bench.journal.calls
    #expect(!calls.contains("source cancel") && !calls.contains("source finish"), "\(calls)")
}

@Test func a803_cancelWhileItRuns() async throws {
    let bench = a803Bench()
    await bench.source.hold()
    let running = Task { try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in }) }
    try await a803Until("the first read") { await bench.journal.calls.contains { $0.hasPrefix("source read") } }
    #expect(try await bench.runner.cancel(moveID: a803Move, workspaceID: a803Workspace, source: bench.source, target: bench.target, targetName: "build-box") == .cancelled)
    await bench.source.release()
    await #expect(throws: CancellationError.self) { try await running.value }
    let calls = await bench.journal.calls
    let target = try #require(calls.firstIndex(of: "target cancel"))
    let source = try #require(calls.firstIndex(of: "source cancel"))
    #expect(target < source)
    #expect(!calls.contains("target finish") && !calls.contains("source finish"))
    #expect(await bench.runner.running == nil)
}

@Test func a803_cancelAfterTargetReadyFinishesSource() async throws {
    let bench = a803Bench()
    // The target finished the move: it refuses the cancel, and says FINISHED when asked.
    await bench.target.setKnown(.finished)
    await bench.target.setCancelRefusal(CommandError(code: .failedPrecondition, message: a803Finished))
    let outcome = try await bench.runner.cancel(moveID: a803Move, workspaceID: a803Workspace, source: bench.source, target: bench.target, targetName: "build-box")
    #expect(outcome == .moved)
    let calls = await bench.journal.calls
    #expect(calls.first == "target cancel")
    #expect(calls.contains("source finish") && !calls.contains("source cancel"), "never two live copies: \(calls)")
    #expect(await bench.source.state == .moved)
}

@Test func a803_sourceAloneOnlyWhenTargetNeverOpened() async throws {
    // No connection to the target, and it never opened this move: the source alone.
    var bench = a803Bench()
    #expect(try await bench.runner.cancel(moveID: a803Move, workspaceID: a803Workspace, source: bench.source, target: nil, targetName: "build-box") == .cancelled)
    #expect(await bench.journal.calls == ["source cancel"])

    // A move that a target opened: never the source alone.
    let journal = A803Journal()
    let source = A803Source(journal: journal)
    let opened = MoveRunner(opened: [a803Move])
    await #expect(throws: MoveRunnerError.unreachable("Connect to build-box to cancel this move.")) {
        try await opened.cancel(moveID: a803Move, workspaceID: a803Workspace, source: source, target: nil, targetName: "build-box")
    }
    #expect(await journal.calls.isEmpty)

    // The same when the target is there but cannot be reached.
    bench = a803Bench()
    let target = bench.target
    await target.setReachable(false)
    let after = MoveRunner(opened: [a803Move])
    await #expect(throws: MoveRunnerError.unreachable("Connect to build-box to cancel this move.")) {
        try await after.cancel(moveID: a803Move, workspaceID: a803Workspace, source: bench.source, target: target, targetName: "build-box")
    }
    #expect(!(await bench.journal.calls.contains("source cancel")))

    // A move that this runner saw opened, from a whole begin.
    bench = a803Bench()
    _ = try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in })
    #expect(await bench.runner.openedMoves == [a803Move])
}

@Test func a803_damagedFileSentAgain() async throws {
    let bench = a803Bench()
    await bench.target.setDamaged("chats.pack")
    #expect(try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in }) == .moved)
    let calls = await bench.journal.calls
    #expect(calls.filter { $0 == "target finish" }.count == 2)
    let firstFinish = try #require(calls.firstIndex(of: "target finish"))
    let after = Array(calls[(firstFinish + 1)...])
    // Begin again for `received`, then that file again from 0, then the finish.
    #expect(after.first == "target begin")
    #expect(after.contains("source read chats.pack 0") && after.contains("target write chats.pack 0 900"))
    #expect(!after.contains { $0.hasPrefix("source read repo.bundle") }, "only the damaged file goes again")
    #expect(await bench.target.received["chats.pack"] == a803Files()[2].data)
    #expect(calls.last == "source finish")
}

@Test func a803_oneMoveAtATime() async throws {
    let bench = a803Bench()
    await bench.source.hold()
    let first = Task { try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in }) }
    try await a803Until("the first move runs") { await bench.runner.running == a803Workspace }
    // A second move, of any workspace, between any hosts.
    let journal = A803Journal()
    let other = A803Source(journal: journal)
    await #expect(throws: MoveRunnerError.busy) {
        try await bench.runner.move(a803Plan(), source: other, target: A803Target(journal: journal), progress: { _ in })
    }
    await #expect(throws: MoveRunnerError.busy) {
        try await bench.runner.goOn(a803Plan(), source: other, target: A803Target(journal: journal), progress: { _ in })
    }
    #expect(await journal.calls.isEmpty, "nothing was sent for the second")
    await bench.source.release()
    #expect(try await first.value == .moved)
    #expect(await bench.runner.running == nil)
}

@Test func a803_chunksNeverLogged() async throws {
    let bench = a803Bench()
    await bench.target.setDamaged("worktree.pack")
    _ = try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in })
    let log = bench.seen.log
    #expect(!log.isEmpty, "the runner logs its commands")
    let marker = Data(a803Marker.utf8)
    for line in log {
        #expect(!line.contains(a803Marker), "\(line)")
        #expect(!line.contains(marker.base64EncodedString().prefix(12)), "\(line)")
        #expect(!line.contains(marker.map { String(format: "%02x", $0) }.joined().prefix(16)), "\(line)")
    }
}

@Test func a803_finishOutOnlyAfterReady() async throws {
    // The target answers a workspace that is not READY: the source is not finished.
    var bench = a803Bench()
    await bench.target.setFinishState(.moving)
    await #expect(throws: MoveRunnerError.notReady(.moving)) {
        try await bench.runner.move(a803Plan(), source: bench.source, target: bench.target, progress: { _ in })
    }
    var calls = await bench.journal.calls
    #expect(!calls.contains("source finish"), "\(calls)")
    #expect(await bench.source.state == .moving)

    // The target refuses the finish: the source is not finished either.
    bench = a803Bench()
    await bench.target.setReachable(true)
    await bench.target.setCancelRefusal(nil)
    let refusal = CommandError(code: .failedPrecondition, message: "origin lacks commits that the package needs: cancel, then move again with the whole history")
    let target = RefusingFinish(inner: bench.target, refusal: refusal)
    await #expect(throws: refusal) {
        try await bench.runner.move(a803Plan(), source: bench.source, target: target, progress: { _ in })
    }
    calls = await bench.journal.calls
    #expect(!calls.contains("source finish"), "\(calls)")
}

/// A target whose `move_in_finish` refuses with one error; every other call
/// goes to `inner`.
private struct RefusingFinish: MoveHost {
    let inner: A803Target
    let refusal: CommandError

    func previewMove(workspaceID: String) async throws -> PWMovePreview { try await inner.previewMove(workspaceID: workspaceID) }
    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> PWMoveManifest {
        try await inner.moveOutPrepare(workspaceID: workspaceID, targetHostID: targetHostID, includeShared: includeShared, fullBundle: fullBundle)
    }
    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> PWMoveChunk {
        try await inner.moveRead(moveID: moveID, file: file, offset: offset)
    }
    func moveOutFinish(moveID: String) async throws -> PWWorkspace { try await inner.moveOutFinish(moveID: moveID) }
    func moveCancel(moveID: String) async throws { try await inner.moveCancel(moveID: moveID) }
    func moveInBegin(manifest: PWMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> PWMoveInStatus {
        try await inner.moveInBegin(manifest: manifest, organizationID: organizationID, projectID: projectID, checkOnly: checkOnly)
    }
    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> PWMoveWritten {
        try await inner.moveWrite(moveID: moveID, file: file, offset: offset, data: data)
    }
    func moveInFinish(moveID: String) async throws -> PWWorkspace {
        await inner.journal.add("target finish")
        throw refusal
    }
}
