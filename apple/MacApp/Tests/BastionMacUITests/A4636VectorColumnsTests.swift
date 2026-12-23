import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4636Visit(
    _ edit: (inout BNDataSchema) -> Void = { _ in }, sqlite: Bool = false
) async throws -> DataRequests {
    let spy = DataRequests()
    let schema = BNDataSchema.with { catalog in
        catalog.namespaces = [.with { space in
            space.name = sqlite ? "main" : "public"
            space.objects = [.with { table in
                table.name = "items"
                table.kind = .table
                table.columns = [
                    .with { $0.name = "embedding"; $0.type = "vector(1536)" },
                    .with { $0.name = "alternate"; $0.type = "vector"; $0.nullable = true }
                ]
            }, DataSample.profiles]
        }]
        edit(&catalog)
    }
    spy.respond = { command in
        switch command {
        case .readDataSchema: return .dataSchema(schema)
        case .readDataStructure(let request) where request.name == "items":
            return .dataStructure(.with {
                $0.object = schema.namespaces[0].objects[0]
                $0.indexes = [.with { $0.name = "items_ann" }]
                $0.indexActivity = [.with { $0.name = "items_ann"; $0.keys = ["embedding"]; $0.accessMethod = "hnsw" }]
            })
        default: return try DataSample.answer(command)
        }
    }
    let model = spy.model
    model.open(sqlite ? DataSample.sqlite.connectionID : DataSample.production.connectionID)
    try await spy.settled()
    model.showStructure(namespace: model.namespace, name: "items", part: .columns, revision: model.structureID)
    try await spy.settled()
    try #require(model.currentStructure?.object.name == "items" && model.page == .structure)
    #expect(spy.bodies.count == 2 && spy.reads.isEmpty)
    return spy
}

@MainActor private func a4636Columns(_ model: DataModel) -> [DataVectorColumns.Column] {
    guard let table = model.currentStructure else { return [] }
    return DataVectorColumns.declarations(in: model, activity: DataIndexActivity(table, kind: model.selected?.kind))
}

@MainActor @Test func a4636_onlyCompleteVectorDeclarationsWithVisibleUniqueNames() async throws {
    let spy = try await a4636Visit { catalog in
        let types = ["VECTOR", " vector", "vector[]", "vector(8)[]", "halfvec(8)", "public.vector", "vector(02)",
                     "vector(0)", "vector(-1)", "vector(٢)", "vector(99999999999999999999)", "vector(2) "]
        var extra = types.enumerated().map { i, type in BNDataColumn.with { $0.name = "field_\(i)"; $0.type = type } }
        for name in ["twice", "twice", "café", "cafe\u{301}", "api_key", "bad\u{202e}name"] {
            extra.append(.with { $0.name = name; $0.type = "vector" })
        }
        catalog.namespaces[0].objects[0].columns += extra
    }
    let columns = a4636Columns(spy.model)
    #expect(columns.map(\.name) == ["embedding", "alternate"])
    #expect(columns.first?.dimensions == 1536 && columns.first?.nullable == false)
    #expect(columns.last?.dimensions == nil && columns.last?.nullable == true)
    let conflict = try await a4636Visit { $0.namespaces[0].enums = [.with { $0.name = "vector" }] }
    #expect(a4636Columns(conflict.model).isEmpty)
    let cut = try await a4636Visit { $0.cut = true }
    #expect(a4636Columns(cut.model).isEmpty)
    let sqlite = try await a4636Visit(sqlite: true)
    #expect(a4636Columns(sqlite.model).isEmpty)
    spy.model.cut = true
    #expect(a4636Columns(spy.model).isEmpty)
    #expect(columns.first?.current(in: spy.model) == false)
}

@MainActor @Test func a4636_indexNeedsAnUnambiguousSimpleKeyAndAnExactSafeReading() async throws {
    let spy = try await a4636Visit()
    let original = try #require(spy.model.currentStructure)
    #expect(a4636Columns(spy.model).first?.index == "Index items_ann · hnsw")
    #expect(a4636Columns(spy.model).last?.index == nil)
    let changes: [(inout BNDataStructure) -> Void] = [
        { $0.indexActivity[0].keys = ["lower(embedding)"] }, { $0.indexActivity[0].keys = ["EMBEDDING"] },
        { $0.indexActivity[0].keys = ["embedding", "embedding"] }, { $0.indexActivity[0].name = "other" },
        { $0.indexes.append(original.indexes[0]) }, { $0.indexActivity.append(original.indexActivity[0]) },
        { $0.indexActivity[0].accessMethod = "secret" }, { $0.indexActivity = [] }
    ]
    for change in changes {
        var changed = original
        change(&changed)
        spy.model.structure = changed
        let column = try #require(a4636Columns(spy.model).first)
        #expect(column.index == nil)
    }
    #expect(spy.bodies.count == 2)
}

@MainActor @Test func a4636_selectionExpiresAcrossFilterTabBackAndHostChanges() async throws {
    let spy = try await a4636Visit()
    let model = spy.model
    let before = try #require(a4636Columns(model).first)
    model.filters = [.with { $0.column = "embedding" }]
    #expect(!before.current(in: model))
    let filtered = try #require(a4636Columns(model).first)
    model.show(.sql)
    model.show(.structure)
    #expect(!filtered.current(in: model))
    let tab = try #require(a4636Columns(model).first)
    #expect(spy.bodies.count == 2)
    model.showTable(namespace: "public", name: "profiles")
    try await spy.settled()
    model.backToTable(grid: model.gridID, revision: model.structureID)
    try await spy.settled()
    #expect(!tab.current(in: model))
    let returned = try #require(a4636Columns(model).first)
    model.open(DataSample.local.connectionID)
    try await spy.settled()
    model.showStructure(namespace: "public", name: "items", part: .columns, revision: model.structureID)
    try await spy.settled()
    #expect(!returned.current(in: model))
    let switched = try #require(a4636Columns(model).first)
    model.hostID = "replacement"
    #expect(!switched.current(in: model) && a4636Columns(model).isEmpty)
}

@MainActor @Test func a4636_disclosureOpensTheChosenColumnOnProductionWithoutAnotherRequest() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let old = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: old), with: key) }

    let spy = try await a4636Visit()
    let model = spy.model
    let size = NSSize(width: 710, height: 960)
    let root = NSHostingView(rootView: DataBrowserView(model: model).frame(width: size.width, height: size.height))
    let owner = host(root, size: size)
    defer { owner.close() }
    @MainActor func node(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let next = queue.popLast() {
            guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
            if next.accessibilityIdentifier?() == id { return next }
            queue += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    let toggle = "data.structure.vectors"
    let button = "data.structure.vector.1"
    let panel = "data.structure.touches.details"
    try await a923Until("vector declarations available") { node(toggle) != nil }
    #expect(node(button) == nil && model.selected?.tag == .production)
    try #require(node(toggle)?.accessibilityPerformPress?() == true)
    try await a923Until("choose alternate") { node(button) != nil }
    #expect(node(button)?.accessibilityLabel?()?.contains("alternate") == true)
    try #require(node(button)?.accessibilityPerformPress?() == true)
    try await a923Until("alternate column details") { node(panel) != nil }
    try #require(node("data.structure.touches.1")?.accessibilityPerformPress?() == true)
    try await a923Until("closed the same column") { node(panel) == nil }
    model.filters = [.with { $0.column = "alternate" }]
    try await a923Until("selection retired after filter") { node(button) == nil && node(toggle) != nil }
    #expect(model.page == .structure && model.selected?.tag == .production)
    #expect(spy.bodies.count == 2 && spy.reads.isEmpty)
}
