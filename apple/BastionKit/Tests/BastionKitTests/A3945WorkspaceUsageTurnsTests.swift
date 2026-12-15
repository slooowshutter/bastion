import SwiftUI
import Testing
@testable import BastionKit

private typealias Reader45 = WorkspaceUsageTurnsReader<UUID>

private struct Tasks45 {
    let workspace = BastionID.make()
    let host = BastionID.make()
    let interval: Range<UInt64> = 20..<100

    var scope: Reader45.Scope {
        .init(visit: UUID(), host: Data(host.utf8), interval: interval, workspace: workspace)
    }

    func chat(_ created: UInt64) -> BNChat {
        .with {
            $0.chatID = BastionID.make()
            $0.createdMs = created
            $0.workspaceID = workspace
            $0.title = "Check formatting"
            $0.state = .running
        }
    }

    func report(_ request: AgentTurnReport.Request) throws -> AgentTurnReport {
        let row = BNUsageRow.with {
            $0.chatID = request.chatID
            $0.turnID = "example"
            $0.tsMs = 80
            $0.turns = 1
            $0.keys = [workspace, request.chatID + "/example", "failed", "missing", "missing"]
        }
        return try #require(AgentTurnReport(.with { $0.rows = [row] }, request: request, hostID: host))
    }

    func rows(_ chats: [BNChat], running: Set<String> = []) -> [WorkspaceUsageTask] {
        WorkspaceUsageTask.rows(workspaceID: workspace, interval: interval, chats: chats, running: running)
    }
}

@Test func a3945_theWireIntervalFollowsTheReportAndChatCreationWithUnambiguousTargets() throws {
    let sample = Tasks45()
    let older = sample.chat(5)
    let newer = sample.chat(30)
    let disputed = sample.chat(25)
    var moved = disputed
    moved.workspaceID = BastionID.make()
    let rows = sample.rows([newer, disputed, moved, sample.chat(100), older, sample.chat(0)], running: [older.chatID])
    #expect(rows.map(\.id) == [older.chatID, newer.chatID])
    #expect(rows.map(\.running) == [true, false])
    #expect(rows.map(\.title) == [older.title, older.title])
    #expect(rows.map { $0.request.query.fromMs } == [20, 30])
    let query = try #require(rows.first?.request.query)
    #expect(query.toMs == 100)
    #expect(query.filter.map(\.key) == [.workspace, .chat])
    #expect(query.filter.map(\.values) == [[sample.workspace], [older.chatID]])
    #expect(query.groupBy == [.workspace, .turn, .turnStatus, .costReported, .durationReported])
}

@MainActor @Test func a3945_renderingNeverStartsAnInspection() throws {
    let sample = Tasks45()
    let chat = sample.chat(10)
    var calls = 0
    let page = WorkspaceUsageTurns(
        visit: UUID(), hostID: sample.host, workspaceID: sample.workspace,
        interval: sample.interval, chats: [chat, sample.chat(30)], running: [chat.chatID],
        current: { _ in calls += 1; return true },
        readTurns: { _ in calls += 1; throw ConnectionError.stopped },
        readCalls: { _ in calls += 1; throw ConnectionError.stopped },
        readPreview: { _ in calls += 1; throw ConnectionError.stopped })
    let view = try #require(page)
    for width: CGFloat in [220, 640] {
        let content = view.frame(width: width)
            .environment(\.colorScheme, width == 220 ? .dark : .light)
            .environment(\.dynamicTypeSize, width == 220 ? .accessibility2 : .medium)
        let image = try #require(ImageRenderer(content: content).cgImage)
        #expect(image.width == Int(width) && image.height > 100)
    }
    #expect(calls == 0)
}

@MainActor @Test func a3945_aMissingChangedOrRefusedChatCannotBorrowAnotherReportAndMayRetry() async throws {
    let sample = Tasks45()
    let scope = sample.scope
    let reader = Reader45()
    let first = try #require(sample.rows([sample.chat(5)]).first?.request)
    let other = try #require(sample.rows([sample.chat(6)]).first?.request)
    var reads = 0
    reader.open(first, in: scope, current: { _ in false }) { request in
        reads += 1
        return try sample.report(request)
    }
    #expect(reader.task == nil && reader.selection == nil)
    reader.open(first, in: scope, current: { _ in true }) { _ in
        reads += 1
        throw CommandError(code: .invalidArgument, message: "Private detail")
    }
    reader.open(first, in: scope, current: { _ in true }) { request in
        reads += 1
        return try sample.report(request)
    }
    await reader.task?.value
    #expect(reads == 1)
    guard case .unavailable(let reason) = reader.selection?.phase else { Issue.record("Missing retry"); return }
    #expect(reason.contains("rejected") && !reason.contains("Private detail"))
    #expect(Reader45.failure(ConnectionError.stopped).contains("connection"))
    #expect(Reader45.failure(CancellationError()).contains("cancelled"))
    reader.open(first, in: scope, current: { _ in true }) { _ in try sample.report(other) }
    await reader.task?.value
    guard case .unavailable(let mismatch) = reader.selection?.phase else { Issue.record("Wrong chat"); return }
    #expect(mismatch.contains("different") && mismatch != reason)
    let wrong = Reader45.Scope(visit: UUID(), host: Data("other".utf8), interval: sample.interval, workspace: sample.workspace)
    reader.open(first, in: wrong, current: { _ in true }) { try sample.report($0) }
    await reader.task?.value
    guard case .unavailable = reader.selection?.phase else { Issue.record("Wrong host"); return }
    reader.open(first, in: scope, current: { _ in true }) { try sample.report($0) }
    await reader.task?.value
    guard case .ready(let value) = reader.selection?.phase else { Issue.record("Retry failed"); return }
    #expect(value.request == first)
    reader.close()
    #expect(reader.selection == nil)
}

@MainActor @Test func a3945_switchingAndRevokingDuringAReadRetireTheOriginalDisclosure() async throws {
    let sample = Tasks45()
    let reader = Reader45()
    let first = try #require(sample.rows([sample.chat(5)]).first?.request)
    let other = try #require(sample.rows([sample.chat(6)]).first?.request)
    let started = AsyncStream<Void>.makeStream()
    let released = AsyncStream<Void>.makeStream()
    reader.open(first, in: sample.scope, current: { _ in true }) { request in
        started.continuation.yield(())
        for await _ in released.stream { break }
        return try sample.report(request)
    }
    let old = try #require(reader.task)
    for await _ in started.stream { break }
    let scope = sample.scope
    reader.open(other, in: scope, current: { _ in true }) { try sample.report($0) }
    await reader.task?.value
    released.continuation.finish()
    await old.value
    #expect(old.isCancelled)
    guard case .ready(let value) = reader.selection?.phase else { Issue.record("Lost active chat"); return }
    #expect(value.request == other && reader.selection?.scope == scope)
    var valid = true
    reader.open(first, in: scope, current: { _ in valid }) { request in
        valid = false
        return try sample.report(request)
    }
    await reader.task?.value
    #expect(reader.selection == nil)
}

@MainActor @Test func a3945_onlyTheVisibleTurnCanLoadToolsAndPreview() async throws {
    let sample = Tasks45()
    let reader = Reader45()
    let request = try #require(sample.rows([sample.chat(5)]).first?.request)
    let other = try #require(sample.rows([sample.chat(6)]).first?.request)
    let report = try sample.report(request)
    let another = try sample.report(other)
    let item = try #require(AgentTurnCalls.Request(turn: report.turns[0], in: report))
    let foreign = try #require(AgentTurnCalls.Request(turn: another.turns[0], in: another))
    reader.open(request, in: sample.scope, current: { _ in true }) { _ in report }
    await reader.task?.value
    let id = try #require(reader.selection?.id)
    var calls = 0
    var valid = true
    let tools: @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls = { target in
        calls += 1
        return try #require(AgentTurnCalls(BNUsageReport(), request: target))
    }
    do {
        _ = try await reader.inspect(foreign, in: id, current: { _ in true }, read: tools)
        Issue.record("Inspected a different chat")
    } catch ConnectionError.stopped {}
    #expect(calls == 0)
    let result = try await reader.inspect(item, in: id, current: { $0 == request }, read: tools)
    #expect(result.request == item && calls == 1)
    let preview: AgentTurnPreview = try await reader.inspect(item, in: id, current: { $0 == request }) { target in
        var page = BNTurnPreview()
        page.target = try #require(AgentTurnPreview.target(target))
        page.failure = "Formatting failed"
        return try #require(AgentTurnPreview(page, request: target))
    }
    #expect(preview.failure?.text == "Formatting failed")
    do {
        _ = try await reader.inspect(item, in: id, current: { _ in valid }) { target in
            valid = false
            return try await tools(target)
        }
        Issue.record("Showed calls after revocation")
    } catch ConnectionError.stopped {}
    #expect(reader.selection == nil)
}
