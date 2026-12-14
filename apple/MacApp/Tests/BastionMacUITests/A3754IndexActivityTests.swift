import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func measured54() -> BNDataStructure {
    var table = DataSample.fightStructure
    table.indexActivity = [
        .with {
            $0.name = "fights_status_ends_at_idx"
            $0.accessMethod = "btree"
            $0.keys = ["status", "ends_at DESC"]
            $0.bytes = 8_192
            $0.scans = 0
        },
        .with {
            $0.name = "fights_pkey"
            $0.accessMethod = "btree"
            $0.keys = ["id"]
            $0.bytes = 16_384
            $0.scans = 50
        },
        .with {
            $0.name = "fights_created_by_idx"
            $0.accessMethod = "hash"
            $0.keys = ["created_by"]
            $0.scans = 25
        }
    ]
    return table
}

@MainActor @Test func a3754_catalogIdentityWinsOverOrderingAndOptionalMeasurementsStayDistinct() throws {
    var table = measured54()
    var facts = DataIndexActivity(table, kind: .postgres)
    #expect(facts.primary?.scans == 50 && facts.fraction(at: 0) == 1)
    #expect(facts.entries[1]?.keys == ["status", "ends_at DESC"])
    #expect(facts.entries[1]?.scans == 0 && facts.fraction(at: 1) == 0)
    #expect(facts.entries[2]?.method == "hash" && facts.fraction(at: 2) == 0.5)
    #expect(facts.entries[2]?.storage == "Size not reported")
    table.indexActivity[0].clearScans()
    table.indexActivity[0].bytes = 0
    table.indexActivity[1].bytes = .max
    table.indexActivity[1].scans = .max
    facts = DataIndexActivity(table, kind: .postgres)
    let primary = try #require(facts.primary)
    #expect(primary.scans == UInt64.max && facts.fraction(at: 0) == 1)
    #expect(primary.storage == "\(UInt64.max.formatted()) bytes")
    #expect(facts.entries[1]?.scanSummary == "Scans not reported" && facts.fraction(at: 1) == nil)
    #expect(facts.entries[1]?.bytes == 0)
    for i in table.indexActivity.indices { table.indexActivity[i].scans = 0 }
    let zeros = DataIndexActivity(table, kind: .postgres)
    #expect(zeros.peak == 0 && zeros.fraction(at: 0) == 0)
    #expect(DataIndexActivity(table, kind: .sqlite).entries.isEmpty)
    #expect(DataIndexActivity(DataSample.fightStructure, kind: .postgres).entries.isEmpty)
}

@MainActor @Test func a3754_noZeroScanNoteFromAmbiguousMissingOrMalformedMeasurements() {
    let source = measured54()
    @MainActor func notes(_ table: BNDataStructure, kind: BNDataKind = .postgres) -> [DataStructureNotes.Note] {
        DataStructureNotes(table: table, namespace: "public", kind: kind) { _ in }.notes
    }
    let changes: [(inout BNDataStructure) -> Void] = [
        { $0.indexActivity = [] }, { $0.indexActivity[0].name = "another" },
        { $0.indexActivity.append(source.indexActivity[0]) }, { $0.indexes.append(source.indexes[1]) },
        { $0.indexActivity[0].keys = [] }, { $0.indexActivity[0].keys = [" "] },
        { $0.indexActivity[0].accessMethod = "\u{202e}btree" },
        { $0.indexActivity[0].name = "é"; $0.indexes[1].name = "e\u{301}" }
    ]
    for change in changes {
        var table = source
        change(&table)
        let facts = DataIndexActivity(table, kind: .postgres)
        #expect(facts.entries[1] == nil)
        #expect(!notes(table).contains { $0.part == .indexes })
    }
    #expect(!notes(source, kind: .sqlite).contains { $0.part == .indexes })
    var table = source
    table.indexActivity[0].clearScans()
    #expect(!notes(table).contains { $0.part == .indexes })
    table.primaryKeyName = "another"
    #expect(DataIndexActivity(table, kind: .postgres).primary == nil)
    table.indexes = []
    table.primaryKeyName = ""
    for i in table.object.columns.indices { table.object.columns[i].keyPosition = 0 }
    #expect(notes(table).contains { $0.text.contains("grid is read only") })
}

@MainActor @Test func a3754_deleteEffectsDescribeTheActualSideAndOnlyKnownActions() {
    let table = measured54()
    for outgoing in [true, false] {
        var key = outgoing ? table.keysOut[0] : table.keysIn[0]
        func effect() -> String? {
            DataKeyEffects.deletion(key, outgoing: outgoing, table: table, namespace: "public")
        }
        let subject = outgoing ? "Deleting the referenced row" : "Deleting a row here"
        key.onDelete = "CASCADE"
        #expect(effect() == subject + (outgoing ? " can also delete matching rows here." : " can also delete rows that reference it."))
        key.onDelete = "RESTRICT"
        #expect(effect()?.contains(outgoing ? "deletion of the referenced row" : "block its deletion") == true)
        key.onDelete = "NO ACTION"
        #expect(effect()?.hasPrefix(subject) == true && effect()?.contains("when checked") == true)
        key.onDelete = "SET NULL"
        #expect(effect()?.hasPrefix(subject) == true && effect()?.contains("NULL") == true)
        key.onDelete = "SET DEFAULT"
        #expect(effect()?.hasPrefix(subject) == true && effect()?.contains("defaults") == true)
        key.onDelete = "unexpected"
        #expect(effect() == nil)
        key.onDelete = "CASCADE"
        key.toColumns = []
        #expect(effect() == nil)
    }
    #expect(DataKeyEffects.deletion(table.keysIn[0], outgoing: true, table: table, namespace: "public") == nil)
}

@MainActor @Test(arguments: [620, 1080]) func a3754_zeroScansLinkOpensReportedIndexesAndKeysStillNavigate(width: Int) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    try await spy.opened("fights")
    let model = spy.model
    spy.respond = { body in
        if case .readDataStructure = body { return .dataStructure(measured54()) }
        return try DataSample.answer(body)
    }
    model.show(.structure)
    try await spy.settled()
    let size = NSSize(width: CGFloat(width), height: 760)
    let root = NSHostingView(rootView: DataStructureView(model: model).frame(width: size.width, height: size.height))
    let owner = host(root, size: size)
    defer { owner.close() }
    @MainActor func node(_ id: String, named name: String = "") -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = queue.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id, name.isEmpty || item.accessibilityLabel?()?.contains(name) == true {
                return item
            }
            queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func words(_ id: String) -> String {
        guard let item = node(id) else { return "" }
        let read: (() -> Any?)? = item.accessibilityValue
        return (item.accessibilityLabel?() ?? "") + " " + (read?() as? String ?? "")
    }
    let note = "data.structure.indexes.zero"
    try await spy.wait { words(note).contains("0 scans in the statistics period") }
    try #require(node(note)?.accessibilityPerformPress?() == true)
    try await spy.wait {
        guard let frame = node("data.structure.heading.Indexes")?.accessibilityFrame?() else { return false }
        return model.structureTarget?.part == .indexes && frame.intersects(owner.frame)
    }
    #expect(words("data.index.details.0").contains("btree"))
    #expect(words("data.index.key.1.1").contains("2.  ends_at DESC"))
    #expect(words("data.index.scans.1").contains("0 scans in the statistics period"))
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3754-indexes-\(width).png")
    try #require(node("data.structure.cascade")?.accessibilityPerformPress?() == true)
    try await spy.wait {
        guard let frame = node("data.structure.heading.Keys")?.accessibilityFrame?() else { return false }
        return model.structureTarget?.part == .keys && frame.intersects(owner.frame)
    }
    #expect(words("data.structure.primary.scans").contains("50 scans"))
    #expect(words("data.keys.incoming.delete").contains("Deleting a row here"))
    #expect(words("data.keys.outgoing.delete").contains("deletion of the referenced row"))
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3754-keys-\(width).png")
    #expect(spy.bodies.count == 2)
    try #require(node("data.structure.link", named: "profiles.id")?.accessibilityPerformPress?() == true)
    try await spy.settled()
    #expect(model.page == .rows && model.object == DataSample.profiles && spy.bodies.count == 3)
}
