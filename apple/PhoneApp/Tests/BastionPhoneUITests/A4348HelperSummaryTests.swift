#if os(macOS)
import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

private func a4348State() -> ChatState {
    var state = ChatState()
    let helper = BNItem.with {
        $0.itemID = "root"
        $0.kind = .toolCall
        $0.toolKind = .agent
        $0.status = .completed
        $0.name = "Task"
    }
    let step = BNItem.with {
        $0.itemID = "first"
        $0.kind = .toolCall
        $0.toolKind = .read
        $0.name = "Read"
        $0.title = "Report.swift"
        $0.status = .failed
        $0.parentItemID = helper.itemID
    }
    state.entries = [helper, step].enumerated().map { index, item in
        ChatEntry(id: item.itemID, turnID: "turn", tsMs: UInt64(index + 1), body: .item(item))
    }
    return state
}

@MainActor @Test func a4348_onlyTheExpandedParentShowsLoadedStepsOnANarrowPhone() async throws {
    let calls = PhoneAgentCalls.loaded(in: a4348State())
    try #require(calls.map(\.id) == ["first", "root"])
    let (window, view) = PhoneSnapshot.laidOutView(
        of: PhoneAgentCallsSheet(calls: calls).frame(width: PhoneTheme.Drawer.width),
        dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "calls." + id }
    }
    #expect(node("helper") == nil)
    try #require(node("row.1")?.press() == true)
    await phoneEventually("only this helper's verified step") {
        node("helper") != nil && node("input") != nil && node("output") != nil
    }
    try #require(node("row.0")?.press() == true)
    await phoneEventually("the child has no helper steps") { node("helper") == nil && node("output") != nil }
    #expect(!window.isVisible)
}
#endif
