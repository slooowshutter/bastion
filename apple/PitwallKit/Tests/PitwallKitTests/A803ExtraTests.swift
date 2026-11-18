import Foundation
import Testing
import os

@testable import PitwallKit

// Card A803, the builder's own tests: what `A803MoveRunnerTests.swift` does
// not reach. One scripted world plays both hosts as CONTRACTS-8.md 7.6 to
// 7.9 say. Its state sits behind a lock, so a `progress` closure can read
// what the target holds at the moment the runner calls it.

private let xWorkspace = "21111111-2222-4333-8444-555555555555"
private let xMove = "baaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
private let xTargetHost = "98999999-8888-4777-8666-555555555555"
private let xFinished = "the move finished on this host"

private struct XCut: Error {}

private struct XFile: Sendable {
    let name: String
    let data: Data
}

private func xFiles() -> [XFile] {
    [
        XFile(name: "repo.bundle", data: Data((0..<2_500).map { UInt8(truncatingIfNeeded: $0 &* 7) })),
        XFile(name: "worktree.pack", data: Data((0..<3_700).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ 1) })),
        XFile(name: "chats.pack", data: Data((0..<900).map { UInt8(truncatingIfNeeded: $0 &* 17 &+ 2) })),
        XFile(name: "rows.json", data: Data((0..<120).map { UInt8(truncatingIfNeeded: $0 &* 19 &+ 3) })),
    ]
}

private struct XState: Sendable {
    var calls: [String] = []
    var files: [XFile]
    // The source.
    var sourceState: PWWorkspaceState = .ready
    /// Reads of this file answer no bytes.
    var emptyReads: String?
    /// "file offset": that read fails once with a cut.
    var cutRead: String?
    // The target.
    var held: [String: Data] = [:]
    var known: PWMoveState = .unspecified
    /// Lacks of the whole begin only: the check-only begin has none.
    var lacksAtBegin: [PWMoveLackKind] = []
    /// Another app writes these bytes of a file right after a begin answered.
    var otherWriter: XFile?
    var cancelRefusal: CommandError?
}

private final class XWorld: Sendable {
    private let lock: OSAllocatedUnfairLock<XState>

    init(files: [XFile] = xFiles()) {
        lock = OSAllocatedUnfairLock(initialState: XState(files: files))
    }

    func with<T: Sendable>(_ body: @Sendable (inout XState) throws -> T) rethrows -> T {
        try lock.withLock(body)
    }

    var calls: [String] { with { $0.calls } }
    var heldTotal: UInt64 { with { $0.held.values.reduce(0) { $0 + UInt64($1.count) } } }

    static func manifest(_ files: [XFile]) -> PWMoveManifest {
        var manifest = PWMoveManifest()
        manifest.version = 1
        manifest.moveID = xMove
        manifest.workspaceID = xWorkspace
        manifest.files = files.map { file in
            var entry = PWMoveFile()
            entry.name = file.name
            entry.bytes = UInt64(file.data.count)
            entry.sha256 = String(repeating: "0", count: 64)
            return entry
        }
        manifest.bytes = files.reduce(0) { $0 + UInt64($1.data.count) }
        return manifest
    }
}

private struct XSource: MoveHost {
    let world: XWorld

    func previewMove(workspaceID: String) async throws -> PWMovePreview {
        world.with { $0.calls.append("source preview") }
        var preview = PWMovePreview()
        preview.head.version = 1
        preview.head.workspaceID = workspaceID
        return preview
    }

    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> PWMoveManifest {
        try world.with { state in
            state.calls.append("source prepare")
            // As an engine: a workspace that is not here is not found; a
            // prepared move answers its manifest again; else a target host
            // ID that is not valid is refused before any change.
            guard workspaceID == xWorkspace else { throw CommandError(code: .notFound, message: "no workspace \(workspaceID)") }
            if state.sourceState == .ready, targetHostID.isEmpty {
                throw CommandError(code: .invalidArgument, message: "not a valid host ID")
            }
            state.sourceState = .moving
            return XWorld.manifest(state.files)
        }
    }

    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> PWMoveChunk {
        try world.with { state in
            state.calls.append("source read \(file) \(offset)")
            if state.cutRead == "\(file) \(offset)" {
                state.cutRead = nil
                throw XCut()
            }
            guard let data = state.files.first(where: { $0.name == file })?.data else {
                throw CommandError(code: .notFound, message: "no such file in this move")
            }
            var chunk = PWMoveChunk()
            chunk.file = file
            chunk.offset = offset
            if state.emptyReads != file {
                let start = Int(min(offset, UInt64(data.count)))
                chunk.data = data.subdata(in: start..<min(data.count, start + 1_000))
            }
            return chunk
        }
    }

    func moveOutFinish(moveID: String) async throws -> PWWorkspace {
        world.with { state in
            state.calls.append("source finish")
            state.sourceState = .moved
            var workspace = PWWorkspace()
            workspace.state = .moved
            return workspace
        }
    }

    func moveCancel(moveID: String) async throws {
        world.with { state in
            state.calls.append("source cancel")
            state.sourceState = .ready
        }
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

private struct XTarget: MoveHost {
    let world: XWorld

    func moveInBegin(manifest: PWMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> PWMoveInStatus {
        world.with { state in
            state.calls.append(checkOnly ? "target check" : "target begin")
            var status = PWMoveInStatus()
            guard !checkOnly else { return status }
            if state.known == .unspecified {
                guard state.lacksAtBegin.isEmpty else {
                    status.lacks = state.lacksAtBegin.map { kind in
                        var lack = PWMoveLack()
                        lack.kind = kind
                        return lack
                    }
                    return status
                }
                state.known = .open
            } else {
                status.state = state.known
            }
            status.moveID = manifest.moveID
            if state.known == .open {
                status.files = manifest.files.map { file in
                    var entry = PWMoveFileStatus()
                    entry.name = file.name
                    entry.received = UInt64(state.held[file.name]?.count ?? 0)
                    return entry
                }
            }
            if let other = state.otherWriter {
                state.otherWriter = nil
                state.held[other.name] = other.data
            }
            return status
        }
    }

    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> PWMoveWritten {
        world.with { state in
            state.calls.append("target write \(file) \(offset) \(data.count)")
            var have = state.held[file] ?? Data()
            var answer = PWMoveWritten()
            answer.file = file
            if offset == UInt64(have.count) {
                have.append(data)
                state.held[file] = have
                answer.written = true
            }
            answer.received = UInt64(have.count)
            return answer
        }
    }

    func moveInFinish(moveID: String) async throws -> PWWorkspace {
        try world.with { state in
            state.calls.append("target finish")
            for file in state.files where (state.held[file.name]?.count ?? 0) < file.data.count {
                throw CommandError(code: .failedPrecondition, message: "the package is not complete")
            }
            state.known = .finished
            var workspace = PWWorkspace()
            workspace.state = .ready
            return workspace
        }
    }

    func moveCancel(moveID: String) async throws {
        try world.with { state in
            state.calls.append("target cancel")
            if let refusal = state.cancelRefusal { throw refusal }
            state.known = .cancelled
        }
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

/// Each `progress` value with what the target held when the runner gave it.
private final class XSeen: Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: [(progress: MoveProgress, held: UInt64)]())
    var values: [(progress: MoveProgress, held: UInt64)] { lock.withLock { $0 } }
    func progresser(_ world: XWorld) -> @Sendable (MoveProgress) -> Void {
        { value in
            let held = world.heldTotal
            self.lock.withLock { $0.append((value, held)) }
        }
    }
}

private func xPlan() -> MovePlan {
    MovePlan(workspaceID: xWorkspace, targetHostID: xTargetHost, targetName: "build-box")
}

private func xBench(files: [XFile] = xFiles()) -> (world: XWorld, source: XSource, target: XTarget, runner: MoveRunner) {
    let world = XWorld(files: files)
    return (world, XSource(world: world), XTarget(world: world), MoveRunner())
}

@Test func a803_writtenFalseGoesOnFromReceived() async throws {
    let bench = xBench()
    let worktree = xFiles()[1].data
    // Another app wrote 1,500 bytes of the worktree pack after the begin answered.
    bench.world.with { $0.otherWriter = XFile(name: "worktree.pack", data: worktree.prefix(1_500)) }
    #expect(try await bench.runner.move(xPlan(), source: bench.source, target: bench.target, progress: { _ in }) == .moved)
    let calls = bench.world.calls
    let refused = try #require(calls.firstIndex(of: "target write worktree.pack 0 1000"))
    #expect(calls[refused + 1] == "source read worktree.pack 1500", "on from `received`: \(calls)")
    #expect(!calls.contains("source read worktree.pack 1000"))
    #expect(bench.world.with { $0.held["worktree.pack"] } == worktree)
}

@Test func a803_emptyChunkIsShortFile() async throws {
    let bench = xBench()
    bench.world.with { $0.emptyReads = "chats.pack" }
    await #expect(throws: MoveRunnerError.shortFile(file: "chats.pack", offset: 0)) {
        try await bench.runner.move(xPlan(), source: bench.source, target: bench.target, progress: { _ in })
    }
    let calls = bench.world.calls
    #expect(!calls.contains { $0.hasPrefix("target write chats.pack") } && !calls.contains("target finish"), "\(calls)")
    #expect(!calls.contains("source finish") && !calls.contains("source cancel"))
    #expect(await bench.runner.running == nil)
}

@Test func a803_lackAtWholeBegin() async throws {
    let bench = xBench()
    bench.world.with { $0.lacksAtBegin = [.disk] }
    do {
        _ = try await bench.runner.move(xPlan(), source: bench.source, target: bench.target, progress: { _ in })
        Issue.record("a move with a lack went on")
    } catch let error as MoveRunnerError {
        guard case .lacks(let lacks) = error else {
            Issue.record("not the lacks: \(error)")
            return
        }
        #expect(lacks.map(\.kind) == [.disk])
    }
    // Nothing more is sent: the source stays prepared, for a cancel or a go on.
    #expect(bench.world.calls == ["source preview", "target check", "source prepare", "target begin"])
    #expect(bench.world.with { $0.sourceState } == .moving)
    #expect(await bench.runner.openedMoves.isEmpty)
    #expect(await bench.runner.running == nil)
}

@Test func a803_sourceErrorInTheMiddle() async throws {
    let bench = xBench()
    bench.world.with { $0.cutRead = "worktree.pack 2000" }
    await #expect(throws: XCut.self) {
        try await bench.runner.move(xPlan(), source: bench.source, target: bench.target, progress: { _ in })
    }
    #expect(await bench.runner.running == nil)
    #expect(!bench.world.calls.contains("target finish"))
    let before = bench.world.calls.count

    // Go on: from where the target stands.
    #expect(try await bench.runner.goOn(xPlan(), source: bench.source, target: bench.target, progress: { _ in }) == .moved)
    let after = Array(bench.world.calls[before...])
    #expect(Array(after.prefix(2)) == ["source prepare", "target begin"])
    #expect(after.first { $0.hasPrefix("source read") } == "source read worktree.pack 2000", "\(after)")
    #expect(!after.contains { $0.hasPrefix("source read repo.bundle") })
    let held = bench.world.with { $0.held }
    for file in xFiles() {
        #expect(held[file.name] == file.data, "\(file.name)")
    }
    #expect(bench.world.with { $0.sourceState } == .moved)
}

@Test func a803_emptyFile() async throws {
    var files = xFiles()
    files.insert(XFile(name: "shared.pack", data: Data()), at: 2)
    let bench = xBench(files: files)
    #expect(try await bench.runner.move(xPlan(), source: bench.source, target: bench.target, progress: { _ in }) == .moved)
    let calls = bench.world.calls
    #expect(!calls.contains { $0.contains("shared.pack") }, "no read, no write: \(calls)")
    #expect(calls.contains("source read chats.pack 0"))
}

@Test func a803_cancelOfAMoveNeverSeen() async throws {
    // The target answers `done`: the target first, then the source.
    var bench = xBench()
    #expect(try await bench.runner.cancel(moveID: xMove, workspaceID: xWorkspace, source: bench.source, target: bench.target, targetName: "build-box") == .cancelled)
    #expect(bench.world.calls == ["target cancel", "source cancel"])

    // The target finished it, and this runner never prepared it: the
    // workspace ID gets the manifest, so the source is finished, never
    // cancelled.
    bench = xBench()
    bench.world.with { state in
        state.known = .finished
        state.cancelRefusal = CommandError(code: .failedPrecondition, message: xFinished)
        state.sourceState = .moving
    }
    #expect(try await bench.runner.cancel(moveID: xMove, workspaceID: xWorkspace, source: bench.source, target: bench.target, targetName: "build-box") == .moved)
    #expect(bench.world.calls == ["target cancel", "source prepare", "target begin", "source finish"])
    #expect(bench.world.with { $0.sourceState } == .moved)
}

@Test func a803_cancelAskRefusedBySource() async throws {
    // The source refuses an empty workspace ID: the refusal of the target
    // holds, and the source is neither cancelled nor finished.
    var bench = xBench()
    bench.world.with { state in
        state.known = .finished
        state.cancelRefusal = CommandError(code: .failedPrecondition, message: xFinished)
        state.sourceState = .moving
    }
    await #expect(throws: CommandError(code: .failedPrecondition, message: xFinished)) {
        try await bench.runner.cancel(moveID: xMove, workspaceID: "", source: bench.source, target: bench.target, targetName: "build-box")
    }
    #expect(bench.world.calls == ["target cancel", "source prepare"])
    #expect(bench.world.with { $0.sourceState } == .moving)

    // A source that holds no prepared move refuses the ask: a cancel never
    // starts a move there.
    bench = xBench()
    bench.world.with { state in
        state.known = .finished
        state.cancelRefusal = CommandError(code: .failedPrecondition, message: xFinished)
    }
    await #expect(throws: CommandError(code: .failedPrecondition, message: xFinished)) {
        try await bench.runner.cancel(moveID: xMove, workspaceID: xWorkspace, source: bench.source, target: bench.target, targetName: "build-box")
    }
    #expect(bench.world.calls == ["target cancel", "source prepare"])
    #expect(bench.world.with { $0.sourceState } == .ready)
}

@Test func a803_progressNeverBehindTarget() async throws {
    // Go on from what the target holds: the bundle and a part of the worktree pack.
    var bench = xBench()
    let files = xFiles()
    bench.world.with { state in
        state.known = .open
        state.held = ["repo.bundle": files[0].data, "worktree.pack": files[1].data.prefix(1_500)]
    }
    var seen = XSeen()
    #expect(try await bench.runner.goOn(xPlan(), source: bench.source, target: bench.target, progress: seen.progresser(bench.world)) == .moved)
    let carrying = seen.values.filter { $0.progress.phase == .carrying }
    #expect(carrying.first?.progress.sent == 4_000, "from what the target holds, not from 0")
    // Once the target said where it stands, the bar is never behind it.
    for value in seen.values where value.progress.phase != .preparing {
        #expect(value.progress.sent >= value.held, "\(value)")
    }
    #expect(seen.values.contains { $0.progress.phase == .preparing && $0.progress.moveID == xMove && $0.progress.total == 7_220 })
    #expect(carrying.count > 3, "each write answered is a new value")
    let last = try #require(seen.values.last?.progress)
    #expect(last.sent == 7_220 && last.total == 7_220)

    // A target that is finishing holds the whole package.
    bench = xBench()
    bench.world.with { state in
        state.known = .finishing
        state.held = Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0.data) })
    }
    seen = XSeen()
    #expect(try await bench.runner.goOn(xPlan(), source: bench.source, target: bench.target, progress: seen.progresser(bench.world)) == .moved)
    let finishing = try #require(seen.values.first { $0.progress.phase == .finishing })
    #expect(finishing.progress.sent == 7_220 && finishing.progress.total == 7_220)
    #expect(bench.world.calls == ["source prepare", "target begin", "target finish", "source finish"])
}
