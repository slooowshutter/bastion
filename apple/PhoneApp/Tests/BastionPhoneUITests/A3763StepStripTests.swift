#if os(macOS)
import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor @Test func a3763_navigatesChronologicallyInAReverseOrderedList() async throws {
    var state = ChatState()
    let events: [(String, UInt64, BNToolStatus)] = [
        ("one", 100, .running), ("one", 300, .completed), ("two", 400, .running), ("two", 1_000, .failed)]
    for (index, step) in events.enumerated() {
        var event = BNAgentEvent()
        event.seq = UInt64(index + 1)
        event.turnID = "turn"
        event.itemID = step.0
        event.tsMs = step.1
        event.itemCompleted.item = .with {
            $0.itemID = step.0
            $0.kind = .toolCall
            $0.toolKind = .read
            $0.name = "Read"
            $0.status = step.2
            $0.title = "README"
            $0.output = step.2 == .running ? "" : "Contents of \(step.0)"
        }
        ChatStore.apply(&state, event)
    }
    let calls = PhoneAgentCalls.loaded(in: state)
    try #require(calls.map(\.id) == ["two", "one"])
    let (window, view) = PhoneSnapshot.laidOutView(
        of: PhoneAgentCallsSheet(calls: calls).frame(width: PhoneTheme.Drawer.width),
        dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ id: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }?.object
    }
    let timeline = "agent.steps.timeline"
    @MainActor func value() -> String? {
        node(timeline)?.accessibilityValueDescription?()
    }
    @MainActor func output() -> String? {
        let selector = NSSelectorFromString("accessibilityValue")
        guard let element = node("calls.output") as? NSObject, element.responds(to: selector) else { return nil }
        return element.perform(selector)?.takeUnretainedValue() as? String
    }
    try #require(node(timeline)?.accessibilityPerformIncrement?() == true)
    await phoneEventually("first measured step") {
        value()?.contains("1/2") == true && output() == "Contents of one"
    }
    try #require(node(timeline)?.accessibilityPerformIncrement?() == true)
    await phoneEventually("failed step's exact details") {
        value()?.contains("2/2") == true && output() == "Contents of two"
    }
    let detail = try #require(value())
    #expect(detail.contains("2/2") && detail.contains("+300 ms") && detail.contains("600 ms"))
}
#endif
