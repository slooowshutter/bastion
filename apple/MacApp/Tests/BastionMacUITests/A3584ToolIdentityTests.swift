import BastionKit
import Testing
@testable import BastionMacUI

private func a3584Entry(
    _ id: String, itemID: String? = nil, when: UInt64 = 10, change: (inout BNItem) -> Void = { _ in }
) -> ChatEntry {
    var item = BNItem()
    item.kind = .toolCall
    item.itemID = itemID ?? id
    item.toolKind = .read
    item.title = "Scores.swift"
    item.status = .completed
    item.inputJson = #"{"file_path":"Scores.swift"}"#
    item.output = "Result \(id)"
    change(&item)
    return ChatEntry(id: id, turnID: "turn", tsMs: when, body: .item(item))
}

@MainActor private func a3584History(_ entries: [ChatEntry]) throws -> (AgentsDetail, [AgentsToolCall]) {
    let dock = try FixtureDock.chat()
    let model = DashboardModel(style: dock.style, defaults: MemoryDefaults())
    let shown = try #require(dock.chat.shown)
    var state = ChatState()
    state.chat = try #require(dock.chat.record(of: shown))
    state.entries = entries
    let agent = DashboardAgent(id: shown.chatID, hostID: shown.hostID, workspaceID: shown.workspaceID,
                               name: "Reader", model: state.chat.model, task: "Read scores", status: .idle)
    dock.chat.sampleState = { [state] id in id == agent.id ? state : nil }
    let link = AgentsLink(chat: dock.chat)
    link.pin(agent.id)
    let source = try #require(link.toolSource(agent))
    return (link.detail(of: agent, timeZone: model.timeZone, locale: model.locale), source.calls(of: .read, model: model))
}

@MainActor @Test func a3584_hiddenAndDuplicateIDsCannotSupplyAnotherCallsContent() throws {
    let (detail, calls) = try a3584History([
        a3584Entry("first"),
        a3584Entry("waiting") { $0.status = .awaitingApproval },
        a3584Entry("alias", itemID: "waiting"),
        a3584Entry("redacted") { $0.redacted = true },
        a3584Entry("alias2", itemID: "redacted"),
        a3584Entry("shared"),
        a3584Entry("alias3", itemID: "shared") { $0.kind = .userMessage },
        a3584Entry("repeated"), a3584Entry("repeated", itemID: "other"),
        a3584Entry("last", when: 22),
    ])
    #expect(detail.steps.map(\.id) == ["first", "last"])
    #expect(detail.tools.map(\.calls) == [2])
    #expect(detail.tools.first?.lastMs == 22)
    #expect(calls.map(\.id) == ["last", "first"])
    #expect(calls.map(\.output) == ["Result last", "Result first"])
    #expect(calls.map(\.when) == [22, 10])
}

@MainActor @Test func a3584_untrustedOrUnrecognizedCallsDoNotAppearInTilesOrSteps() throws {
    let (detail, calls) = try a3584History([
        a3584Entry("different", itemID: "nested"),
        a3584Entry("é", itemID: "e\u{301}"),
        a3584Entry(""), a3584Entry("tab\tid"), a3584Entry("bad\u{202E}id"),
        a3584Entry("redacted") { $0.redacted = true },
        a3584Entry("invalid-status") { $0.status = .UNRECOGNIZED(123) },
        a3584Entry("invalid-kind") { $0.toolKind = .UNRECOGNIZED(123) },
        a3584Entry("empty-kind") { $0.toolKind = .unspecified },
        a3584Entry("empty-status") { $0.status = .unspecified },
    ])
    #expect(calls.isEmpty)
    #expect(detail.steps.isEmpty && detail.tools.isEmpty)
}

@MainActor @Test func a3584_validCallsRetainFieldMaskingAndOpenInNewestFirstOrder() throws {
    let (detail, calls) = try a3584History([
        a3584Entry("cut") { $0.inputCut = true; $0.outputCut = true },
        a3584Entry("pending") { $0.status = .pending },
        a3584Entry("masked") {
            $0.inputJson = #"{"file_path":".env"}"#
            $0.output = "Read .env in this folder"
        },
    ])
    #expect(detail.tools.map(\.calls) == [3])
    #expect(!detail.steps.contains { $0.label.contains("Scores.swift") })
    #expect(calls.map(\.brief) == ["Read", "Read", "Read"])
    #expect(calls.map(\.input) == ["Sensitive content hidden.", "Waiting for input…", "Input was cut by the host."])
    #expect(calls.map(\.output) == ["Sensitive content hidden.", "Waiting for the result…", "Output was cut by the host."])
}
