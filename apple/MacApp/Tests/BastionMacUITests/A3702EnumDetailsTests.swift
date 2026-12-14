import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3702_resolvesOnlyLocalOrQualifiedNamesWithExactQuotingAndBytes() throws {
    var space = BNDataNamespace()
    space.name = "more.records"
    space.enums = [
        .with { $0.name = "phase \"ID\""; $0.labels = ["second", "first"] },
        .with { $0.name = "café"; $0.labels = ["fresh"] },
        .with { $0.name = "stage"; $0.labels = ["initial"] },
    ]
    let catalog = DataEnumCatalog(DataSample.schema.namespaces + [space])
    let qualified = try #require(catalog.resolve(#""more.records"."phase ""ID""""#, in: "public"))
    #expect(qualified.labels == ["second", "first"])
    #expect(catalog.resolve(#""phase ""ID""""#, in: space.name) == qualified)
    #expect(catalog.resolve("\"cafe\u{301}\"", in: space.name) == nil)
    #expect(catalog.resolve("stage", in: "public") == nil)
    #expect(catalog.resolve("more.records.stage", in: "public") == nil)
    #expect(catalog.resolve(#""more.records".stage"#, in: "public")?.labels == ["initial"])
    #expect(catalog.resolve("public.fight_status[]", in: "public") == nil)
    #expect(DataEnumCatalog([]).resolve("fight_status", in: "public") == nil)
    #expect(DataEnumCatalog([space, space]).resolve("stage", in: space.name) == nil)
    space.enums.append(.with { $0.name = "stage" })
    let repeated = DataEnumCatalog([space])
    #expect(repeated.resolve("stage", in: space.name) == nil)
    #expect(repeated.resolve(#""more.records".stage"#, in: "public") == nil)
}

@MainActor @Test func a3702_onlyUnambiguousUsesAndSafeKnownDefaultsAreShown() throws {
    var space = DataSample.schema.namespaces[0]
    var table = DataSample.profiles
    table.columns = [
        .with { $0.name = "status"; $0.type = "fight_status" },
        .with { $0.name = "password"; $0.type = "fight_status"; $0.defaultValue = "'draft'::fight_status" },
        .with { $0.name = "backup"; $0.type = "fight_status"; $0.defaultValue = "\u{202e}initial" },
        .with { $0.name = "unrelated"; $0.type = "fight_metric" },
        .with { $0.name = "duplicate"; $0.type = "fight_status" },
        .with { $0.name = "duplicate"; $0.type = "fight_status" },
    ]
    var repeated = table
    repeated.name = "repeated"
    space.objects = [DataSample.fights, table, repeated, repeated]
    let catalog = DataEnumCatalog([space])
    let item = try #require(catalog.resolve("fight_status", in: "public"))
    let uses = catalog.uses(of: item)
    #expect(uses.map(\.column) == ["status", "status", "password", "backup"])
    #expect(uses.map(\.initial) == ["'draft'::fight_status", "", "Sensitive content hidden.", "Sensitive content hidden."])
}

@MainActor @Test func a3702_selectionExpiresAfterPageSchemaAndHostChanges() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    let index = try #require(DataSample.fights.columns.firstIndex { $0.name == "status" })
    @MainActor func selection() throws -> DataEnumSelection {
        try #require(model.enumSelection(column: index, grid: model.gridID, revision: model.structureID, picker: model.pickerID))
    }
    model.showStructure(namespace: "public", name: "fights", part: .columns, revision: model.structureID)
    try await spy.settled()
    let first = try selection()
    #expect(!model.showEnumUse(-1, in: first))
    #expect(model.showEnumUse(0, in: first))
    #expect(model.structureTarget?.column == index && spy.bodies.count == 1)
    model.show(.sql)
    model.show(.structure)
    #expect(!model.showEnumUse(0, in: first))
    let second = try selection()
    model.schemas[model.selectedID] = DataSample.schema
    #expect(!model.showEnumUse(0, in: second))
    model.showStructure(namespace: "public", name: "fights", part: .columns, revision: model.structureID)
    try await spy.settled()
    let third = try selection()
    model.hostID = "elsewhere"
    #expect(!model.showEnumUse(0, in: third))
    #expect(spy.bodies.count == 2 && spy.reads.isEmpty)
}

@MainActor @Test func a3702_enumTypeOpensWithoutARequestAndUseJumpsToTheReportedColumn() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    var schema = DataSample.schema
    var profiles = DataSample.profiles
    profiles.columns.append(.with { $0.name = "progress"; $0.type = #""public".fight_status"# })
    let index = try #require(schema.namespaces[0].objects.firstIndex(of: DataSample.profiles))
    schema.namespaces[0].objects[index] = profiles
    model.schemas[model.selectedID] = schema
    spy.respond = { body in
        if case .readDataStructure(let read) = body, read.name == profiles.name {
            return .dataStructure(.with { $0.object = profiles })
        }
        return try DataSample.answer(body)
    }
    model.showStructure(namespace: "public", name: "fights", part: .columns, revision: model.structureID)
    try await spy.settled()
    let size = NSSize(width: 1320, height: 960)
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
    try await a923Until("the enum in Columns") { node("data.structure.enum", named: "fight_status") != nil }
    try #require(node("data.structure.enum", named: "fight_status")?.accessibilityPerformPress?() == true)
    try await a923Until("the two known uses") {
        node("data.structure.enum.use", named: "profiles.progress") != nil &&
        node("data.structure.enum.use", named: "fights.status") != nil
    }
    #expect(spy.bodies.count == 1 && spy.reads.isEmpty)
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3702-enum.png")
    try #require(node("data.structure.enum.use", named: "profiles.progress")?.accessibilityPerformPress?() == true)
    try await spy.wait { model.currentStructure?.object == profiles && !model.busy }
    #expect(model.page == .structure && model.structureTarget?.column == profiles.columns.count - 1)
    #expect(spy.bodies.count == 2 && spy.reads.isEmpty)
    #expect(model.previousTable?.name == "fights")
    try await a923Until("the old details are gone") { node("data.structure.enum.use") == nil }
}
