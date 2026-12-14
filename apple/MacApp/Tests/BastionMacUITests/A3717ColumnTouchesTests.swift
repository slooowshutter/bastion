import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@Test func a3717_lexerSkipsCommentsValuesFunctionsDeclarationsAndAmbiguity() throws {
    let source = #"CHECK (note <> 'goal' AND "goal" > 0)"#
    #expect(try DataSQLFormatter.mentions("goal", in: source, kind: .postgres))
    #expect(try DataSQLFormatter.mentions("goal", in: "GOAL > 0", kind: .postgres))
    #expect(try !DataSQLFormatter.mentions("Goal", in: "GOAL > 0", kind: .postgres))
    #expect(try DataSQLFormatter.mentions("big\"Goal", in: #""big""Goal" <> 0"#, kind: .postgres))
    #expect(try !DataSQLFormatter.mentions("café", in: "\"cafe\u{301}\" <> 0", kind: .postgres))
    #expect(try DataSQLFormatter.mentions("Goal", in: "[goal] > 0", kind: .sqlite))
    #expect(try DataSQLFormatter.mentions("Goal", in: "\u{60}goal\u{60} > 0", kind: .sqlite))
    for sql in [
        "CHECK ('goal' <> 'x')", "CHECK ($tag$ goal $tag$ <> '')", #"note <> E'abc\' goal'"#,
        "true /* goal */", "true -- goal\n", "a_goal <> goals", "goal() > 0", "t.goal > 0",
        "age::goal <> 0", #""GOAL" > 0"#,
    ] {
        #expect(try !DataSQLFormatter.mentions("goal", in: sql, kind: .postgres))
    }
    #expect(try !DataSQLFormatter.mentions("goal", in: "CREATE INDEX goal ON goal (status)", kind: .postgres, index: true))
    for sql in ["goal > '", "goal /*", "goal; goal", "goal AND (", "goal)", "goal\u{202e}", "goal IN (SELECT id FROM items)"] {
        #expect(throws: DataSQLFormatter.Failure.self) {
            _ = try DataSQLFormatter.mentions("goal", in: sql, kind: .postgres)
        }
    }
}

@MainActor @Test func a3717_primaryIncomingAndOutgoingKeysKeepTheOrderAndReportedRules() throws {
    var table = DataSample.fightStructure
    table.object.columns[0].keyPosition = 2
    table.object.columns[1].keyPosition = 1
    var key = table.keysOut[0]
    key.fromColumns = ["id", "name"]
    key.toColumns = ["actor", "login"]
    table.keysOut = [key]
    let details = try #require(DataColumnTouches(table, kind: .postgres, namespace: "public", column: 0))
    #expect(details.keys.first?.text == "name, id")
    let to = try #require(details.keys.first { $0.title == "Outgoing to public.profiles" })
    #expect(to.text.contains("id → actor, name → login"))
    #expect(to.text.contains("ON DELETE RESTRICT") && to.text.contains("ON UPDATE NO ACTION"))
    let from = try #require(details.keys.first { $0.title == "Incoming from public.fight_members" })
    #expect(from.text.contains("fight_id → id") && from.text.contains("ON DELETE CASCADE"))
    #expect(details.matches.contains { $0.title == "Index · fights_pkey" && $0.text == table.indexes[0].definition })
    #expect(details.matches.contains { $0.title.hasPrefix("Policy USING") && $0.text == table.policies[0].using })
    table.object.columns[0].keyPosition = 3
    table.keysIn[0].toNamespace = "other"
    table.keysIn.removeLast()
    table.keysOut[0].toColumns.removeLast()
    let malformed = try #require(DataColumnTouches(table, kind: .postgres, namespace: "public", column: 0))
    #expect(malformed.keys.isEmpty && malformed.incomplete)
    table.object.columns.append(table.object.columns[0])
    #expect(DataColumnTouches(table, kind: .postgres, namespace: "public", column: 0) == nil)
}

@MainActor @Test func a3717_definitionMatchesPreserveOnlySafeText() throws {
    var table = DataSample.fightStructure
    let index = try #require(table.object.columns.firstIndex { $0.name == "goal" })
    table.checks.append(.with { $0.name = "unfinished"; $0.definition = "CHECK (goal" })
    table.checks.append(.with { $0.name = "hidden"; $0.definition = "CHECK (goal > 1 /* password */)" })
    table.checks.append(.with { $0.name = "broken"; $0.definition = "CHECK (goal > 1)\u{202e}" })
    let details = try #require(DataColumnTouches(table, kind: .postgres, namespace: "public", column: index))
    #expect(details.incomplete)
    #expect(details.matches.map(\.text) == [table.checks[0].definition, "Sensitive content hidden."])
    table.object.columns[index].name = "password"
    table.checks = [.with { $0.name = "condition"; $0.definition = "CHECK (password IS NOT NULL)" }]
    let hidden = try #require(DataColumnTouches(table, kind: .postgres, namespace: "public", column: index))
    #expect(hidden.matches.map(\.text) == ["Sensitive content hidden."])
}

@MainActor @Test func a3717_disclosureExpiresWithTableRevisionSelectionAndAccount() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    @MainActor func source() -> DataColumnTouches.Source {
        .init(column: 0, grid: model.gridID, revision: model.structureID, picker: model.pickerID)
    }
    model.showStructure(namespace: "public", name: "fights", part: .columns, revision: model.structureID)
    try await spy.settled()
    let before = source()
    #expect(before.inspect(in: model) != nil)
    model.show(.sql)
    model.show(.structure)
    #expect(before.inspect(in: model) == nil)
    let selected = source()
    #expect(selected.inspect(in: model) != nil)
    model.schemas[model.selectedID] = DataSample.schema
    #expect(selected.inspect(in: model) == nil)
    model.showStructure(namespace: "public", name: "fights", part: .columns, revision: model.structureID)
    try await spy.settled()
    let account = source()
    #expect(account.inspect(in: model) != nil)
    model.hostID = "elsewhere"
    #expect(account.inspect(in: model) == nil)
    #expect(spy.bodies.count == 2 && spy.reads.isEmpty)
}

@MainActor @Test func a3717_structureExpandsAndCollapsesInPlaceWithoutAnyRead() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.showStructure(namespace: "public", name: "fights", part: .columns, revision: model.structureID)
    try await spy.settled()
    for width: CGFloat in [710, 1320] {
        let size = NSSize(width: width, height: 960)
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
        let button = "data.structure.touches.0"
        let panel = "data.structure.touches.details"
        try await a923Until("disclosure for id") { node(button) != nil }
        #expect(node(panel) == nil)
        #expect(node(button)?.accessibilityLabel?()?.contains("What touches it, id") == true)
        try #require(node(button)?.accessibilityPerformPress?() == true)
        try await a923Until("expanded details") { node(panel) != nil }
        Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3717-details-\(Int(width)).png")
        try #require(node(button)?.accessibilityPerformPress?() == true)
        try await a923Until("closed details") { node(panel) == nil }
        #expect(model.page == .structure && spy.bodies.count == 1 && spy.reads.isEmpty)
    }
}
