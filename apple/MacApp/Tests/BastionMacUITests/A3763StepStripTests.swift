import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3763_navigatesMeasuredCallsInTheMountedMacHistory() async throws {
    let dock = try FixtureDock.chat()
    let model = DashboardModel(style: dock.style, defaults: MemoryDefaults())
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
    let rows = ChatRows.make(state, timeZone: model.timeZone, locale: model.locale)
    let calls = Array(AgentsToolSource.loaded(in: state, rows: rows).reversed())
    try #require(calls.map(\.id) == ["two", "one"])
    let root = NSHostingView(rootView: AgentsToolCalls(model: model, kind: .read, calls: calls, back: {}).padding())
    let window = host(root, size: NSSize(width: 350, height: 520))
    defer { window.close() }

    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: key) }

    @MainActor func strip() -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var visited = Set<ObjectIdentifier>()
        while let child = pending.popLast() {
            guard visited.insert(ObjectIdentifier(child)).inserted else { continue }
            if child.accessibilityIdentifier?() == "agent.steps.timeline" { return child }
            pending += ((child.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func value() -> String? {
        strip()?.accessibilityValueDescription?()
    }
    try await a923Until("agent step timing") { strip() != nil }
    let initial = try #require(value())
    #expect(initial.contains("2/2") && initial.contains("failed") && initial.contains("600 ms"))
    try #require(strip()?.accessibilityPerformDecrement?() == true)
    try await a923Until("earlier measured step") {
        value()?.contains("1/2") == true
    }
    let first = try #require(value())
    #expect(first.contains("done") && first.contains("200 ms"))
    Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3763-strip.png")
}
