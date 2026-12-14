import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a3759Source(_ namespace: String, _ name: String) -> BNDataViewSource {
    .with { $0.namespace = namespace; $0.name = name }
}

@MainActor private func a3759Loaded(_ name: String = "fight_standings", page: DataPage = .structure,
                                    schema: BNDataSchema = DataSample.schema,
                                    sources: [BNDataViewSource] = [a3759Source("public", "profiles")]) async throws -> DataRequests {
    let spy = DataRequests()
    let model = spy.model
    model.connections = DataSample.connections
    spy.respond = { body in
        switch body {
        case .readDataSchema: return .dataSchema(schema)
        case .readDataRows(var read) where read.namespace == "History":
            read.namespace = "public"
            return try DataSample.answer(.readDataRows(read))
        case .readDataStructure:
            guard case .dataStructure(var table) = try DataSample.answer(body) else { throw DataModel.unexpected }
            table.viewSources = sources
            return .dataStructure(table)
        default: return try DataSample.answer(body)
        }
    }
    try await spy.opened(name)
    model.show(page)
    try await spy.settled()
    try #require(model.currentStructure?.object.name == name && model.page == page)
    return spy
}

@MainActor private func a3759Links(_ model: DataModel) -> DataViewSources? {
    guard let source = model.selected, let table = model.currentStructure else { return nil }
    return DataViewSources(model, table: table, source: source, grid: model.gridID)
}

@MainActor @Test func a3759_liveDefinitionFollowsOnlyTheChosenSourceAndBackRestoresThePage() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    var schema = DataSample.schema
    schema.namespaces.append(.with { $0.name = "History"; $0.objects = [DataSample.profiles] })
    let sources = [a3759Source("public", "profiles"), a3759Source("History", "profiles")]
    for (name, page) in [("fight_standings", DataPage.structure), ("weekly_leaderboard", .sql)] {
        let spy = try await a3759Loaded(name, page: page, schema: schema, sources: sources)
        let model = spy.model
        let size = NSSize(width: 440, height: 730)
        let root = NSHostingView(rootView: DataBrowserView(model: model).frame(width: size.width, height: size.height))
        let owner = host(root, size: size)
        defer { owner.close() }
        @MainActor func node(_ id: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var queue: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let element = queue.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == id { return element }
                queue += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        if page == .structure {
            model.showStructureFact(.definition, grid: model.gridID, revision: model.structureID)
        }
        try await a923Until("the live view source links") {
            guard let frame = node("data.definition.source.1")?.accessibilityFrame?() else { return false }
            return frame.intersects(owner.frame)
        }
        for (index, link) in sources.enumerated() {
            let item = try #require(node("data.definition.source.\(index)"))
            let label = "Open \"\(link.namespace)\".\"profiles\" in Rows"
            #expect(item.accessibilityLabel?() == label)
        }
        Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3759-\(name).png")
        #expect(spy.bodies.count == 2 && spy.reads.count == 1)
        try #require(node("data.definition.source.1")?.accessibilityPerformPress?() == true)
        try await spy.wait { spy.reads.count == 2 && !model.busy }
        #expect(spy.reads.last?.name == "profiles" && spy.reads.last?.namespace == "History")
        #expect(model.page == .rows && model.object == DataSample.profiles && spy.bodies.count == 3)
        try await a923Until("Back to the definition") { node("data.table.back") != nil }
        try #require(node("data.table.back")?.accessibilityPerformPress?() == true)
        try await spy.wait { model.page == page && !model.busy }
        #expect(model.namespace == "public" && model.currentStructure?.object.name == name)
        #expect(spy.bodies.count == 4 && spy.reads.count == 2)
    }
}

@MainActor @Test func a3759_onlyExactCompleteHostFactsBecomeLinks() async throws {
    var schema = DataSample.schema
    var accent = DataSample.profiles
    accent.name = "café"
    var unknown = accent
    unknown.name = "unsupported"
    unknown.kind = .unspecified
    schema.namespaces[0].objects += [accent, unknown]
    schema.namespaces.append(.with { $0.name = "pg_catalog"; $0.objects = [DataSample.profiles] })
    let spy = try await a3759Loaded(schema: schema)
    let model = spy.model
    let valid = a3759Source("public", "profiles")
    var table = try #require(model.currentStructure)
    for targets in [
        [], [valid, valid], [valid, a3759Source("public", "missing")],
        [a3759Source("public", "Profiles")], [a3759Source("PUBLIC", "profiles")],
        [a3759Source("public", "cafe\u{301}")], [a3759Source("public", "unsupported")],
        [a3759Source("public", "fight_standings")], [a3759Source("pg_catalog", "profiles")],
        [a3759Source("", "profiles")], [a3759Source("public", "pro\u{0}files")]
    ] {
        table.viewSources = targets
        model.structure = table
        #expect(a3759Links(model) == nil)
    }
    table.viewSources = [a3759Source("public", accent.name)]
    model.structure = table
    #expect(a3759Links(model)?.links == table.viewSources)
    let source = try #require(model.selected)
    table.viewSources[0].name = "cafe\u{301}"
    #expect(DataViewSources(model, table: table, source: source, grid: model.gridID) == nil)
    table.definition = "  "
    model.structure = table
    #expect(a3759Links(model) == nil)
    #expect(spy.bodies.count == 2)

    let ordinary = try await a3759Loaded("fights")
    #expect(a3759Links(ordinary.model) == nil)
}

@MainActor @Test func a3759_duplicateOrIncompleteCatalogNeverOffersNavigation() async throws {
    for kind in ["namespace", "object", "cut"] {
        var schema = DataSample.schema
        switch kind {
        case "namespace":
            let copy = BNDataNamespace.with { $0.name = "Archive"; $0.objects = [DataSample.profiles] }
            schema.namespaces += [copy, copy]
        case "object": schema.namespaces[0].objects.append(DataSample.profiles)
        default: schema.cut = true
        }
        let source = a3759Source(kind == "namespace" ? "Archive" : "public", "profiles")
        let spy = try await a3759Loaded(schema: schema, sources: [source])
        #expect(a3759Links(spy.model) == nil)
        #expect(spy.bodies.count == 2)
    }
}

@MainActor @Test func a3759_retainedLinkRejectsEveryRetiredSelection() async throws {
    for change in ["host", "workspace", "reply", "schema", "connection", "page", "failure", "home"] {
        let spy = try await a3759Loaded()
        let model = spy.model
        let links = try #require(a3759Links(model))
        #expect(!links.open(1, in: model))
        switch change {
        case "host": model.hostID = "elsewhere"
        case "workspace": model.workspaceID = "elsewhere"
        case "reply": model.structure = model.currentStructure
        case "schema": model.schemas[model.selectedID] = DataSample.schema
        case "connection": model.selectedID = DataSample.preview.connectionID
        case "page": model.show(.sql)
        case "failure": model.failures[model.selectedID] = "Unavailable"
        default: model.home()
        }
        #expect(!links.open(0, in: model))
        #expect(!model.busy && spy.bodies.count == 2)
    }
}
