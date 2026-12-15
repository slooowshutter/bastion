import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a3691Filter(_ column: String, _ value: String, _ op: BNDataFilterOp = .equal) -> BNDataFilter {
    .with { $0.column = column; $0.value = value; $0.op = op }
}

@MainActor private final class A3691Bar {
    let root: NSView
    let window: NSWindow
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    let before: Bool

    init(_ model: DataModel) {
        model.filterOpen = true
        root = NSHostingView(rootView: DataRowsView(model: model).buttonStyle(.plain).background(DataLook.work))
        window = host(root, size: NSSize(width: 940, height: 640))
        before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = app.perform(set, with: NSNumber(value: true), with: key)
    }

    func close() {
        window.close()
        _ = app.perform(set, with: NSNumber(value: before), with: key)
    }

    func button(_ label: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var next = 0
        var seen = Set<ObjectIdentifier>()
        while next < queue.count {
            let item = queue[next]
            next += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityLabel?() == label { return item }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func press(_ label: String) async throws {
        try await a923Until(label) { self.button(label) != nil }
        try #require(button(label)?.accessibilityPerformPress?() == true)
    }

    func field(_ value: String) -> NSTextField? {
        root.layoutSubtreeIfNeeded()
        @MainActor func find(_ view: NSView) -> NSTextField? {
            if let text = view as? NSTextField, text.isEditable, text.stringValue == value { return text }
            for child in view.subviews {
                if let field = find(child) { return field }
            }
            return nil
        }
        return find(root)
    }

    func edit(_ value: String, to replacement: String) async throws -> NSTextView {
        try await a923Until("the original filter field") { self.field(value) != nil }
        let input = try #require(field(value))
        try #require(window.makeFirstResponder(input))
        let editor = try #require(window.firstResponder as? NSTextView)
        if #available(macOS 15, *) { editor.writingToolsBehavior = .none }
        editor.insertText(replacement, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        return editor
    }
}

@MainActor @Test func a3691_appliedRemovalPreservesOtherDraftsDuplicatesAndCurrentSort() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let city = a3691Filter("city", "Paris")
    let name = a3691Filter("username", "m", .startsWith)
    model.apply([city, name, name])
    try await spy.settled()
    model.sort("username")
    try await spy.settled()
    let bar = A3691Bar(model)
    defer { bar.close() }
    _ = try await bar.edit("Paris", to: "Lyon")
    try await a923Until("the modified condition") { bar.button("Revert edits to condition 1") != nil }
    try await bar.press("Add a condition")
    try await a923Until("the appended draft") { bar.button("Discard draft condition 4") != nil }
    #expect(spy.bodies.count == 3)
    try await bar.press("Remove applied condition 2")
    try await spy.wait { spy.reads.count == 4 && !model.busy }
    let request = try #require(spy.reads.last)
    let expected = BNReadDataRows.with {
        $0.workspaceID = model.workspaceID
        $0.connectionID = model.selectedID
        $0.namespace = "public"
        $0.name = "profiles"
        $0.runID = request.runID
        $0.filters = [city, name]
        $0.sortColumn = "username"
    }
    #expect(request == expected && !request.runID.isEmpty && spy.bodies.count == 4)
    try await a923Until("the remaining drafts") {
        bar.button("Discard draft condition 3") != nil && bar.button("Revert edits to condition 1") != nil
    }
    #expect(bar.field("Lyon") != nil)
    Attachment.record(try Snapshotter.png(of: bar.root, size: bar.root.frame.size, scale: 1), named: "a3691-drafts.png")
    try await bar.press("Discard draft condition 3")
    try await bar.press("Revert edits to condition 1")
    try await a923Until("the applied value") { bar.field("Paris") != nil && bar.button("Remove applied condition 1") != nil }
    #expect(spy.bodies.count == 4 && model.filters == [city, name])
    try await bar.press("Clear")
    try await spy.wait { spy.reads.count == 5 && !model.busy }
    #expect(model.filters.isEmpty && spy.reads.last?.sortColumn == "username")
}

@MainActor @Test func a3691_returnAppliesOnceAndAFailedRemovalKeepsLastRowsAndControls() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.apply([a3691Filter("city", "Paris")])
    try await spy.settled()
    let bar = A3691Bar(model)
    defer { bar.close() }
    let text = try await bar.edit("Paris", to: "Lyon")
    try await a923Until("edited value") { bar.button("Revert edits to condition 1") != nil }
    text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    try await a923Until("Return commits one read") { spy.reads.count == 3 && !model.busy }
    let filters = [a3691Filter("city", "Lyon")]
    try #require(model.filters == filters)
    let rows = model.rows
    spy.respond = { _ in throw CommandError(code: .toolFailed, message: "Unavailable") }
    try await bar.press("Remove applied condition 1")
    try await a923Until("the explicit removal fails") { spy.reads.count == 4 && !model.busy }
    #expect(model.error == "Unavailable" && model.rows == rows && model.filters == filters && spy.reads.last?.filters == [])
    try await a923Until("the retained condition") { bar.button("Remove applied condition 1") != nil && bar.field("Lyon") != nil }
    spy.respond = { try DataSample.answer($0) }
    try await bar.press("Remove applied condition 1")
    try await a923Until("the owner retries removal") { spy.reads.count == 5 && !model.busy }
    #expect(model.filters.isEmpty && spy.bodies.count == 5)
}

@MainActor @Test func a3691_hostGridSchemaSelectionAndPanelVersionsRejectStaleCommands() async throws {
    for change in ["host", "workspace", "schema", "connection", "page", "grid", "selection", "panel", "request", "duplicate"] {
        let spy = DataRequests()
        try await spy.opened()
        let model = spy.model
        model.filterOpen = true
        let source = model.filterSource
        try #require(model.acceptsFilters(from: source))
        switch change {
        case "host": model.hostID = "another"
        case "workspace": model.workspaceID = "another"
        case "schema": model.schemas[model.selectedID] = DataSample.schema
        case "connection": model.selectedID = DataSample.preview.connectionID
        case "page": model.show(.structure); try await spy.settled(); model.show(.rows)
        case "grid":
            let page = model.rows
            model.rows = page
        case "selection": model.selectCell(row: 0, column: 0)
        case "panel": model.filterOpen = false; model.filterOpen = true
        case "request": model.request = { try DataSample.answer($0) }
        default: model.connections.append(DataSample.local)
        }
        #expect(!model.acceptsFilters(from: source))
        model.apply([], from: source) { Issue.record("Accepted stale action") }
        #expect(!model.busy && spy.reads.count == 1)
    }
}

@MainActor @Test func a3691_pendingAndReplayedActionsIssueOnlyOneReadAndCannotExposeRelatedValues() async throws {
    let spy = DataRequests()
    try await spy.opened("fights")
    let model = spy.model
    model.filterOpen = true
    let source = model.filterSource
    let active = a3691Filter("status", "active")
    var accepted = 0
    model.apply([active], from: source) { accepted += 1 }
    try #require(model.busy)
    model.apply([], from: model.filterSource) { Issue.record("Overlapping read") }
    try await spy.settled()
    model.apply([], from: source) { Issue.record("Replayed control") }
    #expect(accepted == 1 && model.filters == [active] && spy.bodies.count == 2 && !model.busy)
    let i = try #require(model.rows?.columns.firstIndex { $0.name == "created_by" })
    model.selectCell(row: 0, column: i)
    model.structure = DataSample.fightStructure
    let selection = try #require(model.keySelection)
    let key = try #require(model.outgoingKeys(from: selection).first)
    model.followForeignKey(key, from: selection)
    try await spy.settled()
    model.filterOpen = true
    try #require(model.relatedFilter && model.acceptsFilters(from: model.filterSource, related: true))
    model.apply([], from: model.filterSource) { Issue.record("Edited a private key") }
    #expect(!model.busy && spy.bodies.count == 3 && !model.filters.isEmpty)
    model.backToTable(grid: model.gridID, revision: model.structureID)
    try await spy.settled()
    #expect(model.filters == [active] && model.filterOpen && !model.relatedFilter && spy.bodies.count == 4)
}
