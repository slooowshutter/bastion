#if os(macOS)
import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor @Test func a4427_expansionFollowsTheStripAndRebasesAfterFilteringAtLargeText() async throws {
    var state = ChatState()
    let events: [(String, UInt64, BNToolStatus)] = [
        ("read", 100, .running), ("read", 300, .completed), ("edit", 400, .running), ("edit", 1_000, .failed)
    ]
    for (id, time, status) in events {
        var event = BNAgentEvent()
        event.seq = state.lastSeq + 1
        event.turnID = "turn"
        event.tsMs = time
        event.itemID = id
        event.itemCompleted.item = .with {
            $0.itemID = id
            $0.kind = .toolCall
            $0.toolKind = id == "read" ? .read : .edit
            $0.name = id == "read" ? "Read" : "Edit"
            $0.title = "README"
            $0.status = status
        }
        ChatStore.apply(&state, event)
    }
    let calls = PhoneAgentCalls.loaded(in: state)
    try #require(calls.map(\.id) == ["edit", "read"])
    let (window, view) = PhoneSnapshot.laidOutView(
        of: PhoneAgentCallsSheet(calls: calls).frame(width: PhoneTheme.Drawer.width),
        dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    @MainActor func value() -> String? {
        node("calls.timing")?.object.accessibilityValueDescription?()
    }
    #expect(node("calls.timing") == nil)
    try #require(node("calls.row.0")?.press() == true)
    await phoneEventually("failed edit details, with no live clock") {
        node("calls.timing")?.object.accessibilityLabel?() == "Measured step 2 of 2" && node("calls.output") != nil
    }
    let details = try #require(value())
    #expect(details.contains("+300 ms from the first measured step"))
    #expect(details.contains("Took 600 ms"))
    #expect(details.contains("\(0.75.formatted(.percent)) of measured tool time in this list"))
    try #require(node("agent.steps.timeline")?.object.accessibilityPerformDecrement?() == true)
    await phoneEventually("read details replace the edit") {
        node("calls.timing")?.object.accessibilityLabel?() == "Measured step 1 of 2"
            && value()?.contains("Took 200 ms") == true
    }
    try #require(node("calls.filter.Edit")?.press() == true)
    await phoneEventually("filter clears the old selection") {
        node("calls.timing") == nil && node("calls.row.1") == nil && node("calls.row.0") != nil
    }
    try #require(node("calls.row.0")?.press() == true)
    await phoneEventually("only the edit contributes") {
        node("calls.timing")?.object.accessibilityLabel?() == "Measured step 1 of 1"
    }
    let filtered = try #require(value())
    #expect(filtered.contains("+0 ms") && filtered.contains("Took 600 ms"))
    #expect(filtered.contains(1.0.formatted(.percent)))
}
#endif
