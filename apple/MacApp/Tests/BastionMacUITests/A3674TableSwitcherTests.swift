import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3674_realBreadcrumbFiltersLocallyAndReturnAndBackOpenOneTableEach() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let size = NSSize(width: 1320, height: 720)
    let root = NSHostingView(rootView: DataBrowserView(model: model).frame(width: size.width, height: size.height))
    let owner = host(root, size: size)
    defer { owner.close() }
    @MainActor func node(_ id: String, named name: String = "") -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var next = 0
        var seen = Set<ObjectIdentifier>()
        while next < queue.count {
            let item = queue[next]
            next += 1
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id, name.isEmpty || item.accessibilityLabel?()?.contains(name) == true {
                return item
            }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await a923Until("the table breadcrumb") { node("data.table.search") != nil }
    let path = try #require(node("data.table.search"))
    let value: (() -> Any?)? = path.accessibilityValue
    #expect(value?() as? String == "\(DataSample.local.name) / public / profiles")
    try #require(path.accessibilityPerformPress?() == true)
    @MainActor func field(_ view: NSView) -> NSTextField? {
        if let text = view as? NSTextField, text.isEditable { return text }
        for child in view.subviews {
            if let text = field(child) { return text }
        }
        return nil
    }
    // The test window is never made key.
    let input = try #require(field(root))
    try #require(owner.makeFirstResponder(input))
    let editor = try #require(owner.firstResponder as? NSTextView)
    if #available(macOS 15, *) { editor.writingToolsBehavior = .none }
    editor.insertText("no match", replacementRange: editor.selectedRange())
    try await a923Until("no matching tables") { node("data.table.open") == nil }
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    try #require(owner.makeFirstResponder(input))
    let next = try #require(owner.firstResponder as? NSTextView)
    if #available(macOS 15, *) { next.writingToolsBehavior = .none }
    next.insertText("STANDINGS", replacementRange: NSRange(location: 0, length: next.string.utf16.count))
    try await a923Until("the matching view") { node("data.table.open", named: "fight_standings") != nil }
    #expect(spy.bodies.count == 1 && !model.busy && model.object == DataSample.profiles)
    next.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    try await spy.wait { spy.reads.last?.name == "fight_standings" && !model.busy }
    try await a923Until("the previous table") { node("data.table.back") != nil }
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3674-search.png")
    try #require(node("data.table.back")?.accessibilityPerformPress?() == true)
    try await spy.wait { spy.reads.last?.name == "profiles" && !model.busy }
    try await a923Until("Back has been consumed") { node("data.table.back") == nil }
    #expect(spy.reads.map(\.name) == ["profiles", "fight_standings", "profiles"])
    let narrow = NSSize(width: 420, height: 600)
    let compact = NSHostingView(rootView: DataBrowserView(model: model).frame(width: narrow.width, height: narrow.height))
    let small = host(compact, size: narrow)
    defer { small.close() }
    Attachment.record(try Snapshotter.png(of: compact, size: narrow, scale: 1), named: "a3674-compact.png")
    #expect(spy.bodies.count == 3 && !model.busy)
}

@MainActor @Test func a3674_backRestoresAppliedFiltersSortAndDraftWithoutReadingUnfilteredRows() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    let filter = BNDataFilter.with { $0.column = "city"; $0.op = .equal; $0.value = "Paris" }
    model.sql = "SELECT 1"
    model.filterOpen = true
    model.apply([filter])
    try await spy.settled()
    model.sort("username")
    try await spy.settled()
    model.showTable(namespace: "public", name: "profiles")
    try await spy.settled()
    #expect(model.previousTable == nil && spy.reads.last?.filters == [filter])
    model.showStructure(namespace: "public", name: "fights", part: .keys, revision: model.structureID)
    try await spy.settled()
    #expect(model.page == .structure && model.filters.isEmpty && model.previousTable?.name == "profiles")
    let before = spy.bodies.count
    model.backToTable(grid: model.gridID, revision: model.structureID)
    try await spy.settled()
    let read = try #require(spy.reads.last)
    #expect(read.name == "profiles" && read.sortColumn == "username" && read.filters == [filter])
    #expect(spy.bodies.count == before + 1 && model.page == .rows && model.filterOpen && model.sql == "SELECT 1")
    model.show(.structure)
    try await spy.settled()
    model.showTable(namespace: "public", name: "fights")
    try await spy.settled()
    let count = spy.reads.count
    model.backToTable(grid: model.gridID, revision: model.structureID)
    try await spy.settled()
    #expect(spy.reads.count == count && model.currentStructure?.object == DataSample.profiles && model.page == .structure)
}

@MainActor @Test func a3674_onlyCurrentBackActionsMayReadFromTheSameCatalog() async throws {
    for change in ["host", "workspace", "schema", "connection", "table", "tab", "home", "refresh", "transport"] {
        let spy = DataRequests()
        try await spy.opened()
        let model = spy.model
        model.showTable(namespace: "public", name: "fights")
        try await spy.settled()
        try #require(model.previousTable?.name == "profiles")
        let grid = model.gridID, revision = model.structureID
        switch change {
        case "host": model.hostID = "second"
        case "workspace": model.workspaceID = "second"
        case "schema": model.schemas[model.selectedID] = DataSample.schema
        case "connection": model.selectedID = DataSample.preview.connectionID
        case "table": model.object = DataSample.profiles
        case "tab": model.show(.console)
        case "home": model.home()
        case "transport": model.request = { try DataSample.answer($0) }
        default:
            model.refresh()
            try await spy.settled()
        }
        model.backToTable(grid: grid, revision: revision)
        model.backToTable(grid: model.gridID, revision: model.structureID)
        if change != "tab" { #expect(model.previousTable == nil) }
        #expect(!model.busy && spy.reads.count == 2)
    }
}

@MainActor @Test func a3674_failedCachedRefreshLeavesTheConnectionPickerReachableWithoutAuthorizingReads() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    spy.respond = { _ in throw CommandError(code: .toolFailed, message: "Unavailable") }
    model.refresh()
    try await spy.settled()
    let grid = model.gridID, revision = model.structureID
    #expect(model.currentTablePicker(grid: grid, revision: revision))
    #expect(!model.showTable(namespace: "public", name: "fights", grid: grid, revision: revision))
    model.selectedID = DataSample.preview.connectionID
    #expect(!model.currentTablePicker(grid: grid, revision: revision))
    #expect(spy.bodies.count == 2 && !model.busy)
}

@MainActor @Test func a3674_omitsSystemTablesAndOnlyMarksVerifiedMissingPrimaryKeys() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    var catalog = DataSample.schema
    let tables = catalog.namespaces[0].objects
    let log = try #require(tables.first { $0.name == "webhook_events_log" })
    let view = try #require(tables.first { $0.kind == .view })
    #expect(model.hasNoPrimaryKey(log, in: "public"))
    #expect(!model.hasNoPrimaryKey(view, in: "public"))
    #expect(!model.hasNoPrimaryKey(DataSample.profiles, in: "public"))
    catalog.cut = true
    catalog.namespaces.append(.with { $0.name = "pg_temp_9"; $0.objects = [log] })
    model.schemas[model.selectedID] = catalog
    #expect(!model.hasNoPrimaryKey(log, in: "public"))
    #expect(!model.browserNamespaces.contains { $0.name == "pg_temp_9" })
    model.showTable(namespace: "pg_temp_9", name: log.name)
    #expect(!model.busy && spy.bodies.isEmpty)
    model.open(DataSample.sqlite.connectionID)
    try await spy.settled()
    var sqlite = try #require(model.schema)
    sqlite.namespaces[0].objects.append(.with { $0.name = "sqlite_sequence"; $0.kind = .table })
    model.schemas[model.selectedID] = sqlite
    #expect(model.browserNamespaces.first?.objects.map(\.name) == ["activities"])
}
