import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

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

@MainActor @Test func a4348_inspectorKeepsTheHelperSummaryWithItsOwnCall() async throws {
    let dock = try FixtureDock.chat()
    let model = DashboardModel(style: dock.style, defaults: MemoryDefaults())
    let state = a4348State()
    let calls = AgentsToolSource.loaded(in: state, rows: ChatRows.make(state, timeZone: .gmt, locale: .current))
    try #require(calls.map(\.id) == ["root", "first"])
    let summary = try #require(calls[0].helperSummary)
    #expect(summary.title == "Helper steps · 1 loaded" && summary.text == "1. Read · Failed")
    #expect(calls[1].helperSummary == nil)

    func panel(_ call: LoadedToolCall) -> some View {
        VStack { AgentsCallBlocks(model: model, call: call, prefix: "inspection") }
    }
    let root = NSHostingView(rootView: panel(calls[0]))
    let window = host(root, size: NSSize(width: 320, height: 480))
    defer { window.close() }
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    func fields() -> Set<String> {
        root.layoutSubtreeIfNeeded()
        var nodes: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>(), found = Set<String>()
        while let node = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if let id = node.accessibilityIdentifier?(), id.hasPrefix("inspection.") { found.insert(id) }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return found
    }
    try await a923Until("the parent includes its steps") {
        fields() == ["inspection.helper", "inspection.input", "inspection.output"]
    }
    root.rootView = panel(calls[1])
    try await a923Until("the child shows only its own details") {
        fields() == ["inspection.input", "inspection.output"]
    }
    #expect(!window.isVisible)
}
