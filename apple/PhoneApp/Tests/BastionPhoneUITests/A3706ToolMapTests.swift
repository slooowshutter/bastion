import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private func profile06(_ chat: String, duplicate: Bool = false) throws -> ChatToolAccess {
    var report = BNChatTools()
    report.chatID = chat
    report.builtinKnown = true
    report.tools = ["Read", duplicate ? "Read" : "Edit"].map { name in
        .with {
            $0.key = "builtin:claude:\(name)"
            $0.name = name
            $0.origin = .builtIn
            $0.scope = .workspace
            $0.state = .on
            $0.offered = true
        }
    }
    return try #require(ChatToolAccess(report, chatID: chat))
}

@MainActor @Test func a3706_exactLoadedCallsAndUnverifiedRowsDoNotReadOrSwitchWatches() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("watched session") { model.chat?.state.chat.chatID == "chat-1" && !model.chatCatchingUp }
    for (offset, name) in ["Read", "Something", "Read"].enumerated() {
        var event = BNAgentEvent()
        event.turnID = "turn"
        event.seq = UInt64(offset + 1)
        event.itemID = "call-\(offset)"
        var item = BNItem()
        item.itemID = event.itemID
        item.kind = .toolCall
        item.toolKind = .read
        item.name = name
        item.title = "Read"
        item.status = .completed
        item.output = "Result \(offset)"
        event.itemCompleted.item = item
        try await setup.host.pushSessionEvent(event, chat: "chat-1")
    }
    try await setup.upsert(.idle, lastSeq: 3)
    await phoneEventually("loaded tool calls") {
        model.chat?.state.lastSeq == 3 && model.hosts.first?.work.chats.first?.lastSeq == 3
    }
    let watched = await setup.host.subscribes
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: setup.record.id, workspaceID: "ws-1"))
    let current = try #require(PhoneAgentCalls(model, values: values))
    func source(visible: Bool) -> PhoneToolAccess.Source {
        PhoneToolAccess.Source(id: current.id, connection: current.connection,
                               history: { PhoneAgentCalls(model, values: values) }, current: { visible })
    }
    let shown = source(visible: true)
    #expect(source(visible: false).loaded() == nil)
    let watch = try #require(shown.loaded())
    let access = try profile06("chat-1")
    let map = watch.map(access)
    #expect(map.total == 3)
    let tool = try #require(map.rows.first)
    let calls = try #require(tool.calls)
    #expect(calls.map(\.id) == ["call-2", "call-0"])
    #expect(calls.first?.output == "Result 2")
    #expect(map.rows.last?.calls?.isEmpty == true)
    let ambiguous = watch.map(try profile06("chat-1", duplicate: true))
    #expect(ambiguous.rows.allSatisfy { $0.calls == nil })
    let other = watch.map(try profile06("other"))
    #expect(other.total == nil)
    #if os(macOS)
    let sheet = PhoneAgentCallsSheet(calls: calls, tool: tool.access.name).frame(width: 290)
    let image = try PhoneSnapshot.png(drawing: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    Attachment.record(image, named: "a3706-selected-tool-large.png")
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    #expect(nodes.contains { $0.id == "access.calls.title" })
    #expect(!nodes.contains { $0.id == "calls.access" || $0.id == "calls.done" })
    #endif
    #expect(await setup.host.subscribes == watched)
    let commands = await setup.host.commands.filter { if case .setPresence = $0 { false } else { true } }
    #expect(commands.isEmpty)
    model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(shown.loaded() == nil)
    model.unwatchChat()
    #expect(shown.loaded() == nil)
}
