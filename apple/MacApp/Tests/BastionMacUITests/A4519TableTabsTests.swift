import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4519_compactChipsRestoreRowsAndCloseWithoutARead() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    model.sql = "SELECT 1"
    let filter = BNDataFilter.with { $0.column = "city"; $0.op = .equal; $0.value = "Paris" }
    model.filterOpen = true
    model.apply([filter])
    try await spy.settled()
    model.sort("username")
    try await spy.settled()
    model.showTable(namespace: "public", name: "fights")
    try await spy.settled()

    let size = NSSize(width: 560, height: 640)
    let root = NSHostingView(rootView: DataBrowserView(model: model).frame(width: size.width, height: size.height))
    let window = host(root, size: size)
    defer { window.close() }
    @MainActor func node(_ id: String, _ label: String = "") -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id, label.isEmpty || item.accessibilityLabel?() == label { return item }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    try await spy.wait { node("data.table.tab", "public.profiles")?.isAccessibilityEnabled?() == true }
    #expect(node("data.table.tab.add") != nil && node("data.table.tab.close", "Close public.fights") == nil)
    #expect(spy.bodies.count == 4)
    try #require(node("data.table.tab", "public.profiles")?.accessibilityPerformPress?() == true)
    try await spy.wait { !model.busy && spy.reads.last?.name == "profiles" }
    #expect(spy.bodies.count == 5 && spy.reads.last?.filters == [filter] && spy.reads.last?.sortColumn == "username")
    #expect(model.sql == "SELECT 1" && model.filterOpen)
    try await spy.wait { node("data.table.tab.close", "Close public.fights")?.isAccessibilityEnabled?() == true }
    try #require(node("data.table.tab.close", "Close public.fights")?.accessibilityPerformPress?() == true)
    try await spy.wait { node("data.table.tab", "public.fights") == nil }
    #expect(!model.busy && model.previousTable?.name == "fights" && spy.bodies.count == 5)
    try #require(node("data.table.back")?.accessibilityPerformPress?() == true)
    try await spy.wait { !model.busy && spy.reads.last?.name == "fights" }
    #expect(spy.bodies.count == 6 && model.tableTabs.count == 2 && model.sql == "SELECT 1")
    #expect(model.previousTable == nil && !window.isVisible)
}

@MainActor @Test func a4519_exactNamespacesBusyAndReplacedCatalog() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    var catalog = DataSample.schema
    catalog.namespaces.append(.with { $0.name = "other"; $0.objects = [DataSample.profiles] })
    model.schemas[model.selectedID] = catalog
    spy.respond = { body in
        guard case .readDataRows(var read) = body else { throw DataModel.unexpected }
        read.namespace = "public"
        return try DataSample.answer(.readDataRows(read))
    }
    for namespace in ["public", "other"] {
        model.showTable(namespace: namespace, name: "profiles")
        try await spy.settled()
    }
    #expect(model.tableTabs.map(\.namespace) == ["public", "other"])
    let source = try #require(model.tableTabSource)
    let first = try #require(model.tableTabs.first?.id)
    let current = try #require(model.tableTabs.last?.id)
    model.closeTableTab(current, from: source)
    model.selectTableTab(current, from: source)
    #expect(!model.busy && model.tableTabs.count == 2 && spy.bodies.count == 2)
    model.selectTableTab(first, from: source)
    try #require(model.busy)
    model.selectTableTab(current, from: source)
    try await spy.settled()
    #expect(spy.reads.map(\.namespace) == ["public", "other", "public"])
    model.selectTableTab(current, from: source)
    model.closeTableTab(current, from: source)
    #expect(model.tableTabs.count == 2 && !model.busy)
    let updated = try #require(model.tableTabSource)
    model.schemas[model.selectedID] = catalog
    model.selectTableTab(current, from: updated)
    #expect(model.tableTabs.isEmpty && model.tableTabSource == nil && spy.bodies.count == 3 && !model.busy)
}

@MainActor @Test func a4519_foreignKeyFiltersStayOutOfTabsAndReconnectEndsTheVisit() async throws {
    let spy = DataRequests()
    try await spy.opened("fights")
    let model = spy.model
    model.structure = DataSample.fightStructure
    let column = try #require(model.rowColumns?.firstIndex { $0.name == "created_by" })
    model.selectCell(row: 0, column: column)
    let selection = try #require(model.keySelection)
    let key = try #require(model.outgoingKeys(from: selection).first)
    model.followForeignKey(key, from: selection)
    try await spy.settled()
    try #require(model.relatedFilter && !model.filters.isEmpty)
    let first = try #require(model.tableTabs.first?.id)
    model.selectTableTab(first, from: try #require(model.tableTabSource))
    try await spy.settled()
    #expect(model.tableTabs.map(\.name) == ["fights"] && model.tableTabs.allSatisfy { $0.filters.isEmpty })
    #expect(model.previousTable?.relatedFilter == true)
    let visit = try #require(model.tableTabSource)
    model.request = { try DataSample.answer($0) }
    model.selectTableTab(first, from: visit)
    #expect(model.tableTabs.isEmpty && model.tableTabSource == nil && !model.busy && spy.bodies.count == 3)
}
