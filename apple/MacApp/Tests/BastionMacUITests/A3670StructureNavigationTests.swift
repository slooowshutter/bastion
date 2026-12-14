import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3670_realSidebarFactsAndForeignKeyOnlyReadTheChosenObjects() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.openBrowser()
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
    try await a923Until("the sidebar table name") { node("data.table.open", named: "fights") != nil }
    try #require(node("data.table.open", named: "fights")?.accessibilityPerformPress?() == true)
    try await spy.wait { spy.reads.last?.name == "fights" && !model.busy }
    model.show(.structure)
    try await a923Until("the cascade and trigger links") {
        node("data.structure.cascade") != nil && node("data.structure.triggers") != nil
    }
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3670-facts.png")
    try #require(node("data.structure.cascade")?.accessibilityPerformPress?() == true)
    try await a923Until("the Keys section") {
        guard let frame = node("data.structure.heading.Keys")?.accessibilityFrame?() else { return false }
        return model.structureTarget?.part == .keys && frame.intersects(owner.frame)
    }
    #expect(spy.bodies.count == 2)
    try #require(node("data.structure.link", named: "profiles.id")?.accessibilityPerformPress?() == true)
    try await spy.wait { spy.reads.last?.name == "profiles" && !model.busy }
    #expect(model.page == .rows && model.object == DataSample.profiles && spy.bodies.count == 3)
    model.show(.structure)
    try await a923Until("the row security link") { node("data.structure.rls.warning") != nil }
    try #require(node("data.structure.rls.warning")?.accessibilityPerformPress?() == true)
    try await a923Until("the empty Policies section") {
        guard let frame = node("data.structure.heading.Policies")?.accessibilityFrame?() else { return false }
        return model.structureTarget?.part == .policies && frame.intersects(owner.frame)
    }
    #expect(spy.bodies.count == 4 && model.currentStructure?.policies.isEmpty == true)
}

@MainActor @Test func a3670_rejectsOldLinksEvenWithTheSameTableAndConnectionNames() async throws {
    for change in ["host", "workspace", "schema", "connection", "table", "tab", "home"] {
        let spy = DataRequests()
        try await spy.opened("fights")
        let model = spy.model
        model.show(.structure)
        try await spy.settled()
        let revision = model.structureID, grid = model.gridID
        switch change {
        case "host": model.hostID = "second"
        case "workspace": model.workspaceID = "another"
        case "schema": model.schemas[model.selectedID] = DataSample.schema
        case "connection": model.selectedID = DataSample.preview.connectionID
        case "table": model.object = DataSample.profiles
        case "tab": model.show(.console)
        default: model.home()
        }
        #expect(!model.showTable(namespace: "public", name: "profiles", grid: grid, revision: revision))
        model.showStructureFact(.triggers, grid: grid, revision: revision)
        #expect(!model.busy && model.structureTarget == nil && spy.bodies.count == 2)
    }
}

@MainActor @Test func a3670_rejectsDuplicateOrByteDifferentIdentifiers() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    @MainActor func follow(_ name: String) -> Bool {
        model.showTable(namespace: "public", name: name, grid: model.gridID, revision: model.structureID)
    }
    var schema = DataSample.schema
    var extra = DataSample.profiles
    extra.name = "café"
    schema.namespaces[0].objects.append(extra)
    model.schemas[model.selectedID] = schema
    #expect(!follow("cafe\u{301}"))
    schema.namespaces[0].objects.append(DataSample.profiles)
    model.schemas[model.selectedID] = schema
    #expect(!follow("profiles"))
    schema.namespaces.append(DataSample.schema.namespaces[0])
    model.schemas[model.selectedID] = schema
    #expect(!follow("fights"))
    model.schemas[model.selectedID] = DataSample.schema
    model.connections.append(DataSample.local)
    #expect(!follow("fights"))
    #expect(spy.bodies.isEmpty && !model.busy)
}

@MainActor @Test func a3670_notesDoNotGuessFromMissingKeysUnrelatedCascadesOrViews() {
    var table = DataSample.fightStructure
    @MainActor func parts(_ kind: BNDataKind = .postgres) -> [DataStructureSection] {
        DataStructureNotes(table: table, namespace: "public", kind: kind) { _ in }.notes.map(\.part)
    }
    #expect(parts() == [.keys, .triggers])
    table.keysIn = [table.keysIn[0]]
    table.keysIn[0].toName = "another"
    table.triggers = []
    #expect(parts().isEmpty)
    table.object.columns.removeAll()
    table.primaryKeyName = ""
    table.indexes = []
    #expect(parts().isEmpty)
    table.object.columns = [.with { $0.name = "member" }]
    table.rowSecurity = false
    #expect(parts() == [.policies, .keys])
    #expect(parts(.sqlite) == [.keys])
    table.object.kind = .view
    #expect(parts().isEmpty)
}

@MainActor @Test func a3670_replacingTheSchemaRetiresAnAlreadyDispatchedLinkRead() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    var pending: CheckedContinuation<Void, Never>?
    var returned = false
    defer { pending?.resume() }
    spy.respond = { body in
        if case .readDataRows = body {
            await withCheckedContinuation { pending = $0 }
            returned = true
        }
        return try DataSample.answer(body)
    }
    try #require(model.showTable(namespace: "public", name: "profiles", grid: model.gridID, revision: model.structureID))
    try await spy.wait { pending != nil }
    let read = try #require(spy.reads.first)
    model.schemas[model.selectedID] = DataSample.schema
    pending?.resume()
    pending = nil
    try await spy.wait { returned && spy.bodies.count == 2 }
    #expect(spy.bodies.last == .stopDataRun(.with { $0.runID = read.runID }))
    #expect(model.rows == nil && !model.busy)
}
