#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4161_narrowSelectedToolShowsAccessBesideTheLoadedCalls() throws {
    var entry = BNToolEntry()
    entry.name = "Grep"
    entry.key = "builtin:claude:Grep"
    entry.origin = .builtIn
    entry.offered = true
    entry.scope = .workspace
    entry.state = .on
    var report = BNChatTools()
    report.chatID = "thread"
    report.builtinKnown = true
    report.tools = [entry]
    let access = try #require(ChatToolAccess(report, chatID: "thread"))
    var state = ChatState()
    state.chat.chatID = report.chatID
    state.chat.agent = "claude"
    var item = BNItem()
    item.itemID = "call"
    item.name = entry.name
    item.kind = .toolCall
    item.toolKind = .search
    item.title = "Read"
    item.status = .completed
    state.entries = [ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))]
    let row = try #require(AgentToolMap(access: access, state: state).rows.first)
    let calls = try #require(row.calls)
    let sheet = PhoneAgentCallsSheet(calls: calls, tool: row.access.name, activityDescription: row.activityDescription)
        .frame(width: 290)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { window.close() }
    let nodes = a3012Nodes(root)
    let activity = try #require(nodes.first { $0.id == "access.calls.activity" }?.object)
    let value: (() -> Any?)? = activity.accessibilityValue
    let text = value?() as? String ?? activity.accessibilityLabel?()
    #expect(text == "Built-in · Available · Search requests")
    #expect(nodes.contains { $0.id == "access.calls.title" })
    #expect(nodes.contains { $0.id == "calls.row.0" })
    #expect(!window.isVisible)
}
#endif
