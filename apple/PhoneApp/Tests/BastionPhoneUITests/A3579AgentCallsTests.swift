import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3579Item(_ id: String, _ status: BNToolStatus = .completed, _ tool: BNToolKind = .read) -> BNItem {
    .with {
        $0.itemID = id
        $0.kind = .toolCall
        $0.toolKind = tool
        $0.title = "Fixture"
        $0.status = status
    }
}

private func a3579State(_ items: [BNItem]) -> ChatState {
    var state = ChatState()
    state.entries = items.enumerated().map { index, item in
        ChatEntry(id: item.itemID, turnID: "turn", tsMs: UInt64(index), body: .item(item))
    }
    return state
}

@Test func a3579_newestFirstAcrossAllCallsAndGenuineStatuses() {
    let items = [
        a3579Item("a"), a3579Item("b", .running), a3579Item("c", .failed, .edit),
        a3579Item("d", .declined), a3579Item("e", .cancelled), a3579Item("f", .pending),
        a3579Item("g", .completed, .execute), a3579Item("h", .awaitingApproval),
    ]
    let calls = PhoneAgentCalls.loaded(in: a3579State(items))
    #expect(calls.map(\.id) == ["g", "f", "e", "d", "c", "b", "a"])
    #expect(calls.map(\.status) == ["done", "running", "stopped", "denied", "failed", "running", "done"])
    #expect(calls.first?.when == 6 && calls.last?.when == 0)
    #expect(calls.first?.category == "Terminal" && calls.first?.output == "No output recorded.")
    #expect(calls.first(where: { $0.id == "f" })?.input == "Waiting for input…")
    #expect(calls.first(where: { $0.id == "b" })?.output == "Waiting for the result…")
    #expect(calls.filter(\.failed).map(\.output) == ["No error details recorded.", "No error details recorded."])
}

@Test func a3579_rejectsUnverifiedEntriesIncludingRedactedAndUnsupportedCalls() {
    var redacted = a3579Item("hidden")
    redacted.redacted = true
    var state = a3579State([
        a3579Item(""), a3579Item("bad\nid"), a3579Item("a"), a3579Item("a", .failed),
        a3579Item("b", .UNRECOGNIZED(99)), a3579Item("c", .completed, .UNRECOGNIZED(99)),
        a3579Item("d", .unspecified), redacted, a3579Item("different"),
    ])
    state.entries[state.entries.count - 1].id = "elsewhere"
    #expect(PhoneAgentCalls.loaded(in: state).isEmpty)
    var forged = a3579State([a3579Item("x", .awaitingApproval), a3579Item("x"), a3579Item("real")])
    forged.entries[1].id = "other"
    #expect(PhoneAgentCalls.loaded(in: forged).map(\.id) == ["real"])
    var equivalent = a3579State([a3579Item("é")])
    equivalent.entries[0].id = "e\u{301}"
    #expect(PhoneAgentCalls.loaded(in: equivalent).isEmpty)
}

@Test func a3579_checksCompleteCaptionAndPayloadBeforeShorteningAndNeverShowsCutData() throws {
    var first = a3579Item("a")
    first.title = String(repeating: "x", count: Limits.toolTitleMax) + " .env"
    first.inputJson = #"{"file":"sample.swift"}"#
    first.output = "contents"
    var second = a3579Item("b", .failed, .execute)
    second.inputJson = #"{"command":"read\n.env"}"#
    second.output = #"[{"\u0070assword":null}]"#
    var third = a3579Item("c", .failed)
    third.inputJson = "fragment"
    third.inputCut = true
    third.output = "incomplete"
    third.outputCut = true
    var fourth = a3579Item("d")
    fourth.inputJson = #"{"cut":true}"#
    let calls = PhoneAgentCalls.loaded(in: a3579State([first, second, third, fourth]))
    let safe = try #require(calls.last)
    #expect(safe.title == "Read" && safe.input == first.inputJson && safe.output == first.output)
    let hidden = try #require(calls.first(where: { $0.id == "b" }))
    #expect(hidden.title == "Terminal")
    #expect(hidden.input == "Sensitive content hidden." && hidden.output == "Sensitive content hidden.")
    #expect(calls.prefix(2).map(\.input) == ["Input was cut by the host.", "Input was cut by the host."])
    #expect(calls.first(where: { $0.id == "c" })?.output == "Output was cut by the host.")
}

@MainActor @Test func a3579_onlyTheCurrentWorkspaceOnTheHeldConnectionAndWatchMayReadCalls() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("live chat") { model.chat?.state.chat.chatID == "chat-1" && !model.chatCatchingUp }
    let watches = await setup.host.subscribes
    var event = BNAgentEvent()
    event.seq = 1
    event.turnID = "turn"
    event.itemID = "item"
    event.itemCompleted.item = a3579Item("item")
    try await setup.host.pushSessionEvent(event, chat: "chat-1")
    try await setup.upsert(.idle, lastSeq: 1)
    await phoneEventually("stored tool and current session") {
        model.chat?.state.lastSeq == 1 && model.hosts.first?.work.chats.first?.lastSeq == 1
    }
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: setup.record.id, workspaceID: "ws-1"))
    let history = try #require(PhoneAgentCalls(model, values: values))
    #expect(history.calls.map(\.id) == ["item"])
    var changed = values
    changed.recordID = "other"
    #expect(PhoneAgentCalls(model, values: changed) == nil)
    changed = values
    changed.connected = false
    #expect(PhoneAgentCalls(model, values: changed) == nil)
    changed = values
    changed.workspace.branch = "elsewhere"
    #expect(PhoneAgentCalls(model, values: changed) == nil)
    changed = values
    changed.projectID = "other"
    #expect(PhoneAgentCalls(model, values: changed) == nil)
    changed = values
    changed.chatID = "other"
    #expect(PhoneAgentCalls(model, values: changed) == nil)
    changed = values
    changed.tabs += values.tabs
    #expect(PhoneAgentCalls(model, values: changed) == nil)
    model.modelListsConnection[setup.record.id, default: 0] += 1
    let next = try #require(PhoneAgentCalls(model, values: values))
    #expect(history.id != next.id)
    #expect(await setup.host.subscribes == watches)
    #expect(await setup.answers().isEmpty)
    try await setup.upsert(.idle, lastSeq: 2)
    await phoneEventually("host is ahead of the session") { model.hosts.first?.work.chats.first?.lastSeq == 2 }
    #expect(PhoneAgentCalls(model, values: values) == nil)
    model.unwatchChat()
    #expect(PhoneAgentCalls(model, values: values) == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3579_accessibleCategoryAndExpansionWorkAtLargestTextSize() async throws {
    var edit = a3579Item("edit", .failed, .edit)
    edit.output = "Fixture error"
    let calls = PhoneAgentCalls.loaded(in: a3579State([a3579Item("read"), edit]))
    let (window, view) = PhoneSnapshot.laidOutView(
        of: PhoneAgentCallsSheet(calls: calls).frame(width: PhoneTheme.Drawer.width),
        dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    func press(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    try press("calls.filter.Edit")
    await phoneEventually("only the chosen tool") {
        node("calls.row.0")?.object.accessibilityLabel?()?.contains("failed") == true && node("calls.row.1") == nil
    }
    #expect(node("calls.output") == nil)
    try press("calls.row.0")
    await phoneEventually("both details visible") { node("calls.output") != nil && node("calls.input") != nil }
    try press("calls.filter.All")
    await phoneEventually("show all and clear open details") { node("calls.output") == nil && node("calls.row.1") != nil }
}
#endif
