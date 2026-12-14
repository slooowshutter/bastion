#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func a4045History() -> [LoadedToolCall] {
    var state = ChatState()
    let tools: [(BNToolKind, BNToolStatus)] = [
        (.read, .completed), (.execute, .completed), (.read, .running), (.edit, .pending), (.execute, .awaitingApproval)
    ]
    state.entries = tools.enumerated().map { index, tool in
        var item = BNItem()
        item.itemID = "call-\(index)"
        item.kind = .toolCall
        item.toolKind = tool.0
        item.status = tool.1
        item.inputJson = "not for the heading"
        return ChatEntry(id: item.itemID, turnID: "turn", tsMs: UInt64(index), body: .item(item))
    }
    return PhoneAgentCalls.loaded(in: state)
}

@MainActor private func a4045Label(_ id: String, in view: NSView) -> String? {
    view.layoutSubtreeIfNeeded()
    guard let object = a3012Nodes(view).first(where: { $0.id == id })?.object else { return nil }
    if let label = object.accessibilityLabel?(), !label.isEmpty { return label }
    let value: (() -> Any?)? = object.accessibilityValue
    return value?() as? String
}

@MainActor @Test func a4045_loadedHeadingAndActivityFollowOnlyTheVisibleCalls() async throws {
    let calls = a4045History()
    try #require(calls.count == 4)
    let sheet = PhoneAgentCallsSheet(calls: calls).frame(width: 284)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    #expect(a4045Label("calls.count", in: view) == "4 loaded calls")
    #expect(a4045Label("calls.activity", in: view)?.hasPrefix("1 running · 1 pending") == true)
    for (name, count, activity) in [("Read", "2 loaded calls", "1 running"), ("Edit", "1 loaded call", "1 pending"),
                                    ("Terminal", "1 loaded call", "Loaded history only"), ("All", "4 loaded calls", "1 running · 1 pending")] {
        let button = try #require(a3012Nodes(view).first { $0.id == "calls.filter." + name })
        #expect(button.press())
        await phoneEventually("only \(name) calls are counted") {
            a4045Label("calls.count", in: view) == count && a4045Label("calls.activity", in: view)?.hasPrefix(activity) == true
        }
    }
}

@MainActor @Test func a4045_singleToolAndRecordedHeadingsKeepScopeAndEmptyStatesAtLargeText() throws {
    let calls = a4045History().filter { $0.category == "Terminal" }
    try #require(calls.count == 1)
    for empty in [true, false] {
        let shown = empty ? [] : calls
        let name = empty ? "Edit" : "Terminal"
        let sheet = PhoneAgentCallsSheet(calls: shown, tool: name).frame(width: 284)
        let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        #expect(a4045Label("access.calls.title", in: view) == name)
        #expect(a4045Label("access.calls.count", in: view) == (empty ? "0 loaded calls" : "1 loaded call"))
        #expect((a4045Label("calls.empty", in: view) != nil) == empty)
        #expect(a4045Label("calls.count", in: view) == nil)
        let recorded = PhoneAgentCallsSheet(calls: shown, hasEarlierEvents: !empty)
        let (snapshot, root) = PhoneSnapshot.laidOutView(of: recorded, dynamicTypeSize: .large)
        defer { snapshot.orderOut(nil) }
        #expect(a4045Label("calls.count", in: root) == (empty ? "0 recorded calls" : "1 recorded call"))
        #expect(a4045Label("inspect.recent.scope", in: root)?.contains(empty ? "last check" : "Earlier events") == true)
        #expect((a4045Label("calls.empty", in: root) != nil) == empty)
    }
}
#endif
