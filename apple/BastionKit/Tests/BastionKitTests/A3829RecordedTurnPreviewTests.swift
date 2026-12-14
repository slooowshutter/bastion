import Foundation
import Testing
@testable import BastionKit

private func preview29(_ message: String) throws -> AgentTurnPreview {
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.createdMs = 1
    }
    let source = BNUsageRow.with {
        $0.chatID = chat.chatID
        $0.turnID = "worker"
        $0.tsMs = 10
        $0.turns = 1
        $0.keys = [chat.workspaceID, chat.chatID + "/worker", "failed", "missing", "missing"]
    }
    let scope = try #require(AgentTurnReport.Request(chat: chat, fromMs: 1, toMs: 20))
    let report = try #require(AgentTurnReport(.with { $0.rows = [source] }, request: scope, hostID: BastionID.make()))
    let item = try #require(AgentTurnCalls.Request(turn: report.turns[0], in: report))
    var page = BNTurnPreview()
    page.target = try #require(AgentTurnPreview.target(item))
    page.prompt = message
    page.promptCut = true
    page.failure = "Process exited"
    return try #require(AgentTurnPreview(page, request: item))
}

@MainActor @Test func a3829_explicitOnlyAndNoPreviewForAnotherChat() async throws {
    let data = try preview29("First prompt")
    let next = try preview29("Another prompt")
    let reader = RecordedTurnReader()
    var reads = 0
    #expect(reader.task == nil)
    reader.open(data.request) { _ in reads += 1; return data }
    reader.open(data.request) { _ in reads += 1; return next }
    await reader.task?.value
    #expect(reads == 1)
    guard case .ready(let value) = reader.phase(for: data.request),
          case .closed = reader.phase(for: next.request) else {
        Issue.record("The preview was shown on the wrong turn")
        return
    }
    #expect(RecordedTurnReader.text(value.prompt) == "First prompt\n… Preview shortened")
    #expect(RecordedTurnReader.text(value.response) == "No recorded text")
    #expect(value.failure?.text == "Process exited")
    reader.close()
    reader.open(next.request) { _ in data }
    await reader.task?.value
    guard case .unavailable = reader.phase(for: next.request) else {
        Issue.record("A different turn was displayed")
        return
    }
}

@MainActor @Test func a3829_failedReadCanReopenAndAnOlderReplyCannotReplaceIt() async throws {
    let data = try preview29("Latest")
    let reader = RecordedTurnReader()
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    reader.open(data.request) { _ in
        started.continuation.yield(())
        for await _ in release.stream { break }
        throw CancellationError()
    }
    let old = try #require(reader.task)
    for await _ in started.stream { break }
    reader.close()
    reader.open(data.request) { _ in throw CommandError(code: .invalidArgument, message: "Private") }
    await reader.task?.value
    guard case .unavailable = reader.phase(for: data.request) else {
        Issue.record("The error must be shown as unavailable")
        return
    }
    reader.close()
    reader.open(data.request) { _ in data }
    await reader.task?.value
    release.continuation.finish()
    await old.value
    guard case .ready(let value) = reader.phase(for: data.request) else {
        Issue.record("The earlier read replaced the new one")
        return
    }
    #expect(value.prompt.text == "Latest")
    reader.close()
    if case .closed = reader.phase(for: data.request) { return }
    Issue.record("Hiding must discard the prior response")
}
