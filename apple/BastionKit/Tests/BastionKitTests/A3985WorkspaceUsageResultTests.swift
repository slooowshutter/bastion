import SwiftUI
import Testing
@testable import BastionKit

private typealias Results85 = WorkspaceUsageTurnsReader<UUID>

private struct Task85 {
    let host = BastionID.make()
    let workspace = BastionID.make()
    let interval: Range<UInt64> = 100..<1_000

    var scope: Results85.Scope {
        .init(visit: UUID(), host: Data(host.utf8), interval: interval, workspace: workspace)
    }

    func task(_ configure: (inout BNChat) -> Void = { _ in }) throws -> WorkspaceUsageTask {
        var chat = BNChat()
        chat.chatID = BastionID.make()
        chat.workspaceID = workspace
        chat.title = "Check formatting"
        chat.createdMs = 180
        chat.lastSeq = 9
        chat.state = .idle
        configure(&chat)
        return try #require(WorkspaceUsageTask.rows(workspaceID: workspace, interval: interval, chats: [chat],
                                                    running: []).first)
    }

    func report(_ request: AgentTurnReport.Request, _ turns: [(String, UInt64, String)]) throws -> AgentTurnReport {
        var raw = BNUsageReport()
        for (id, ms, status) in turns {
            raw.rows.append(.with {
                $0.chatID = request.chatID
                $0.turnID = id
                $0.tsMs = ms
                $0.turns = 1
                $0.keys = [workspace, request.chatID + "/" + id, status, "missing", "missing"]
            })
        }
        return try #require(AgentTurnReport(raw, request: request, hostID: host))
    }

    func preview(_ item: AgentTurnCalls.Request, response: String = "Done") throws -> AgentTurnPreview {
        var reply = BNTurnPreview()
        reply.target = try #require(AgentTurnPreview.target(item))
        reply.prompt = "Check the document"
        reply.response = response
        if item.turn.outcome == .failed {
            reply.failure = "Missing document"
            reply.failureCut = true
        }
        return try #require(AgentTurnPreview(reply, request: item))
    }
}

@MainActor @Test func a3985_resultIsForTheExactTaskAndNewestRecordedTurn() async throws {
    let sample = Task85()
    let row = try sample.task()
    let reader = Results85()
    let scope = sample.scope
    var turns = [AgentTurnReport.Request]()
    var previews = [AgentTurnCalls.Request]()
    reader.openResult(row, in: scope, current: { $0 == row.request }, read: { request in
        turns.append(request)
        return try sample.report(request, [("earlier", 220, "failed"), ("answer", 880, "completed")])
    }, preview: { item in
        previews.append(item)
        return try sample.preview(item, response: "**No active markdown**")
    })
    await reader.task?.value
    #expect(turns == [row.request])
    #expect(turns.first?.fromMs == 180 && turns.first?.toMs == 1_000)
    #expect(previews.map(\.request) == [row.request] && previews.first?.turn.id == "answer")
    guard case .result(let value) = reader.selection?.phase else { Issue.record("Missing result"); return }
    #expect(value.title == "Result" && value.recordedMs == 880)
    #expect(value.text == "**No active markdown**")
    let content = WorkspaceUsageResultView(value: value).frame(width: 220).environment(\.dynamicTypeSize, .accessibility2)
    let image = try #require(ImageRenderer(content: content).cgImage)
    #expect(image.width == 220 && image.height > 0)

    let shown = try #require(reader.selection)
    #expect(shown.matches(row))
    let changed = try sample.task { $0.chatID = row.id; $0.lastSeq += 1 }
    #expect(!shown.matches(changed))
    let running = try sample.task { $0.chatID = row.id; $0.state = .running }
    #expect(!shown.matches(running))
    reader.open(row.request, in: scope, current: { _ in true }) {
        try sample.report($0, [("answer", 880, "completed")])
    }
    await reader.task?.value
    guard case .ready(let report) = reader.selection?.phase else { Issue.record("No recorded turns"); return }
    #expect(report.request == row.request && previews.count == 1)
    #expect(reader.selection?.id != shown.id && reader.selection?.resultSequence == nil)
}

@MainActor @Test func a3985_failureShowsItsOwnErrorAndEmptyResponseDoesNotSubstituteAnEarlierTurn() async throws {
    let sample = Task85()
    let row = try sample.task { $0.state = .exited }
    let reader = Results85()
    var previews = [String]()
    for outcome in ["failed", "completed"] {
        reader.openResult(row, in: sample.scope, current: { _ in true }, read: {
            try sample.report($0, [("latest", 990, outcome), ("earlier", 500, "completed")])
        }, preview: { item in
            previews.append(item.turn.id)
            return try sample.preview(item, response: outcome == "failed" ? "Partial response" : "")
        })
        await reader.task?.value
        guard case .result(let value) = reader.selection?.phase else { Issue.record("Missing detail"); return }
        #expect(value.title == (outcome == "failed" ? "Error" : "Result"))
        #expect(value.text == (outcome == "failed" ? "Missing document\n… Preview shortened" : "No recorded text"))
        #expect(value.recordedMs == 990)
        reader.close()
    }
    #expect(previews == ["latest", "latest"])
}

@MainActor @Test func a3985_onlyOneCompletedOrFailedLatestRecordCanProvideText() async throws {
    let sample = Task85()
    let row = try sample.task()
    let reader = Results85()
    var previews = 0
    let reports: [[(String, UInt64, String)]] = [
        [],
        [("a", 900, "completed"), ("z", 900, "failed")],
        [("a", 400, "completed"), ("z", 900, "unknown")],
        [("a", 400, "completed"), ("z", 900, "max_turns")],
        [("a", 400, "completed"), ("z", 900, "interrupted")]
    ]
    for turns in reports {
        reader.openResult(row, in: sample.scope, current: { _ in true }, read: {
            try sample.report($0, turns)
        }, preview: { item in
            previews += 1
            return try sample.preview(item)
        })
        await reader.task?.value
        guard case .missing(let reason) = reader.selection?.phase else { Issue.record("Accepted incomplete result"); return }
        #expect(!reason.isEmpty)
    }
    #expect(previews == 0)
}

@MainActor @Test func a3985_runningOrUnverifiedTasksDoNotAskForResults() throws {
    let sample = Task85()
    let reader = Results85()
    let changes: [(inout BNChat) -> Void] = [
        { $0.state = .running }, { $0.state = .starting }, { $0.state = .requiresAction },
        { $0.state = .limitWait }, { $0.pendingApprovals = 1 }, { $0.queued = 1 },
        { $0.turnStartedMs = 220 }, { $0.lastSeq = 0 }
    ]
    for change in changes {
        let row = try sample.task(change)
        #expect(row.resultSequence == nil)
        reader.openResult(row, in: sample.scope, current: { _ in true }, read: { _ in
            Issue.record("Sent a report request for unfinished work")
            throw ConnectionError.stopped
        }, preview: { try sample.preview($0) })
        #expect(reader.selection == nil && reader.task == nil)
    }
}

@MainActor @Test func a3985_unavailableOldHostForeignResultAndRevocationStayPrivate() async throws {
    let sample = Task85()
    let row = try sample.task()
    let reader = Results85()
    let scope = sample.scope
    let report = try sample.report(row.request, [("latest", 990, "completed")])
    let other = try sample.report(sample.task().request, [("latest", 990, "completed")])
    let turn = try #require(other.turns.first)
    let foreign = try #require(AgentTurnCalls.Request(turn: turn, in: other))
    reader.openResult(row, in: scope, current: { _ in true }, read: { _ in report }, preview: { _ in
        throw CommandError(code: .invalidArgument, message: "Private details")
    })
    await reader.task?.value
    guard case .unavailable(let reason) = reader.selection?.phase else { Issue.record("Missing refusal"); return }
    #expect(!reason.contains("Private details"))
    reader.openResult(row, in: scope, current: { _ in true }, read: { _ in report }, preview: { _ in
        try sample.preview(foreign)
    })
    await reader.task?.value
    guard case .unavailable = reader.selection?.phase else { Issue.record("Accepted another task"); return }
    var live = true
    reader.openResult(row, in: scope, current: { _ in live }, read: { _ in report }, preview: { item in
        live = false
        return try sample.preview(item)
    })
    await reader.task?.value
    #expect(reader.selection == nil && !live)
}

@MainActor @Test func a3985_closingDuringPreviewAndReopeningTheSameTaskRetiresTheOldReply() async throws {
    let sample = Task85()
    let row = try sample.task()
    let reader = Results85()
    let scope = sample.scope
    let report = try sample.report(row.request, [("latest", 990, "completed")])
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    reader.openResult(row, in: scope, current: { _ in true }, read: { _ in report }, preview: { item in
        started.continuation.yield(())
        for await _ in release.stream { break }
        return try sample.preview(item, response: "Prior")
    })
    let old = try #require(reader.task)
    for await _ in started.stream { break }
    reader.close()
    #expect(old.isCancelled && reader.selection == nil)
    reader.openResult(row, in: scope, current: { _ in true }, read: { _ in report }, preview: {
        try sample.preview($0, response: "Current")
    })
    await reader.task?.value
    release.continuation.finish()
    await old.value
    guard case .result(let value) = reader.selection?.phase else { Issue.record("Lost active result"); return }
    #expect(value.text == "Current")
}
