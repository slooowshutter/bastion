import Foundation
import Testing
@testable import BastionKit

private struct Branch24: Sendable {
    let host = BastionID.make()
    var project: BNProject
    var space: BNWorkspace
    let request: BranchHistory.Request
    var snapshot: BNBranchCommits

    init() throws {
        let project = BNProject.with {
            $0.projectID = BastionID.make()
            $0.kind = .git
            $0.settings.baseBranch = "develop"
        }
        let space = BNWorkspace.with {
            $0.workspaceID = BastionID.make()
            $0.projectID = project.projectID
            $0.state = .ready
            $0.branch = "work/café"
            $0.createdMs = 20_000
        }
        self.project = project
        self.space = space
        let live = try #require(BranchHistory.Request(workspace: space, project: project))
        request = live
        let head = String(repeating: "a", count: 40)
        let base = String(repeating: "b", count: 40)
        snapshot = .with {
            $0.target = live.target
            $0.head = head
            $0.base = base
            $0.commits = [.with {
                $0.sha = head
                $0.committedMs = 10_000
                $0.subject = "Add search"
                $0.files = 3
                $0.linesAdded = 7
                $0.linesRemoved = 8
            }]
        }
    }

    func read(_ edit: (inout BNBranchCommits) -> Void = { _ in }) throws -> BranchHistory? {
        var next = snapshot
        edit(&next)
        return try BranchHistory(next, request: request, hostID: host)
    }
}

@Test func a3824_localAndTrackingReportsRetainCutDatesAndSelectedIdentity() throws {
    let data = try Branch24()
    let history = try #require(try data.read())
    #expect(history.request == data.request && history.hostID == data.host)
    #expect(history.commits == data.snapshot.commits && !history.cut && !history.remoteBase)
    #expect(history.commits[0].committedMs < data.space.createdMs)
    let cut = try #require(try data.read { $0.remoteBase = true; $0.cut = true })
    #expect(cut.remoteBase && cut.cut && cut.commits.count == 1)
    let quiet = try data.read { $0.commits = []; $0.head = $0.base }
    #expect(quiet?.commits.isEmpty == true)
    #expect(try data.read { $0.commits = []; $0.cut = true } == nil)
    #expect(try data.read { $0.target.branch = "work/cafe\u{301}" } == nil)
    #expect(try data.read { $0.target.baseBranch = "trunk" } == nil)
    #expect(try data.read { $0.target.workspaceCreatedMs += 1 } == nil)
    #expect(try data.read { $0.target.workspaceID = BastionID.make() } == nil)
    #expect(try data.read { $0.target.projectID = BastionID.make() } == nil)
}

@Test func a3824_rejectsAmbiguousHistoryAndHidesUnsafeSubjects() throws {
    let data = try Branch24()
    #expect(try data.read { $0.commits += $0.commits } == nil)
    #expect(try data.read { $0.head = String(repeating: "d", count: 40) } == nil)
    #expect(try data.read { $0.base = String(repeating: "0", count: 40) } == nil)
    #expect(try data.read { $0.commits[0].sha = "short" } == nil)
    #expect(try data.read { $0.commits[0].committedMs = UInt64.max } == nil)
    #expect(try data.read { $0.commits[0].files = 0 } == nil)
    #expect(try data.read { $0.commits[0].subject = String(repeating: "é", count: Limits.prTitleMax) } == nil)
    for text in ["", "Unexpected\nline", "Hidden\u{202e}direction", "See https://example.invalid", "Authorization:"] {
        let safe = try #require(try data.read { $0.commits[0].subject = text })
        #expect(safe.commits[0].subject == "Commit subject unavailable" && safe.commits[0].subjectCut)
    }
}

@Test func a3824_plainMovedArchivedOrUnverifiedWorkspacesHaveNoHistoryAction() throws {
    var data = try Branch24()
    func eligible() -> Bool { BranchHistory.Request(workspace: data.space, project: data.project) != nil }
    #expect(eligible())
    data.space.archivedMs = 1
    #expect(!eligible())
    data.space.archivedMs = 0
    data.space.moveID = BastionID.make()
    #expect(!eligible())
    data.space.moveID = ""
    data.project.settings.baseBranch = "refs/../other"
    #expect(!eligible())
    data.project.settings.baseBranch = "main"
    data.project.kind = .folder
    #expect(!eligible())
}

private actor BranchTransport24: Transport, TransportDialer {
    let source: Branch24
    let inbox = AsyncStream<Data>.makeStream()
    private(set) var requests = [BNReadBranchCommits]()

    init(_ fixture: Branch24) { source = fixture }
    func dial() -> any Transport { self }
    func close() async { inbox.continuation.finish() }
    func receive() async throws -> Data? {
        var reader = inbox.stream.makeAsyncIterator()
        return await reader.next()
    }

    func send(_ frame: Data) async throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else {
            Issue.record("Unexpected transport message")
            inbox.continuation.finish()
            return
        }
        var response = BNHostMessage()
        switch packet.body {
        case .hello:
            response.welcome.protocol = Limits.protocolVersion
            response.welcome.hostID = source.host
        case .ping(let ping): response.pong.nonce = ping.nonce
        case .command(let command):
            guard case .readBranchCommits(let request) = command.body else {
                Issue.record("Unexpected command")
                inbox.continuation.finish()
                return
            }
            requests.append(request)
            response.commandResult.commandID = command.commandID
            switch requests.count {
            case 1:
                response.commandResult.error.code = .invalidArgument
                response.commandResult.error.message = "Private error"
            case 2:
                response.commandResult.branchCommits = source.snapshot
                response.commandResult.branchCommits.target.branch += "-replacement"
            default:
                response.commandResult.branchCommits = source.snapshot
            }
        default: return
        }
        inbox.continuation.yield(try FrameCodec.encode(response))
    }
}

@Test func a3824_onlyExplicitReadsReachTheVerifiedConnectionWithoutFallback() async throws {
    let data = try Branch24()
    let host = BranchTransport24(data)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read(_ pin: String, _ epoch: Int) async throws -> BranchHistory {
        try await client.branchHistory(data.request, generation: epoch, expectedHostID: pin)
    }
    await #expect(throws: ConnectionError.stopped) { try await read(data.host, generation - 1) }
    await #expect(throws: ConnectionError.stopped) { try await read("another", generation) }
    #expect(await host.requests.isEmpty)
    do {
        _ = try await read(data.host, generation)
        Issue.record("Unsupported host was accepted")
    } catch let error as CommandError {
        #expect(error.code == .invalidArgument && !error.message.contains("Private"))
    }
    #expect(await host.requests.count == 1)
    await #expect(throws: CommandError.self) { try await read(data.host, generation) }
    let report = try await read(data.host, generation)
    #expect(report.hostID == data.host && report.commits == data.snapshot.commits)
    #expect(await host.requests == Array(repeating: data.request.target, count: 3))
}
