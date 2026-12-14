import BastionKit
import SwiftUI

/// A catalog name identifies an index only within this one structure.
/// PostgreSQL identifiers can be byte-distinct even when Swift considers them equal.
struct DataIndexActivity {
    struct Entry {
        let method: String
        let keys: [String]
        let bytes: UInt64?
        let scans: UInt64?

        var storage: String {
            guard let bytes else { return "Size not reported" }
            return "\(bytes.formatted()) \(bytes == 1 ? "byte" : "bytes")"
        }

        var scanSummary: String {
            guard let scans else { return "Scans not reported" }
            return "\(scans.formatted()) \(scans == 1 ? "scan" : "scans") in the statistics period"
        }
    }

    private(set) var entries: [Int: Entry] = [:]
    private(set) var peak: UInt64 = 0
    private(set) var primary: Entry?

    init(_ table: BNDataStructure, kind: BNDataKind?) {
        guard kind == .postgres, table.hasObject, table.object.kind == .table || table.object.kind == .materializedView,
              Self.valid(table.object.name), !table.indexActivity.isEmpty else { return }
        let indexes = Dictionary(grouping: table.indexes, by: { Data($0.name.utf8) })
        let readings = Dictionary(grouping: table.indexActivity, by: { Data($0.name.utf8) })
        for (i, index) in table.indexes.enumerated() {
            let name = Data(index.name.utf8)
            guard Self.valid(index.name), indexes[name]?.count == 1, let group = readings[name], group.count == 1,
                  let row = group.first, Self.valid(row.accessMethod), !row.keys.isEmpty,
                  row.keys.allSatisfy(Self.valid) else { continue }
            let entry = Entry(method: row.accessMethod, keys: row.keys, bytes: row.hasBytes ? row.bytes : nil,
                              scans: row.hasScans ? row.scans : nil)
            entries[i] = entry
            if let scans = entry.scans { peak = max(peak, scans) }
        }
        let keys = table.object.columns.filter { $0.keyPosition > 0 }.sorted { $0.keyPosition < $1.keyPosition }
        guard !keys.isEmpty, table.indexes.count(where: \.primary) == 1,
              let position = table.indexes.firstIndex(where: \.primary),
              table.indexes[position].unique, table.indexes[position].name.utf8.elementsEqual(table.primaryKeyName.utf8),
              let row = entries[position], row.keys.count == keys.count,
              Set(keys.map(\.name)).count == keys.count,
              keys.enumerated().allSatisfy({ Int($1.keyPosition) == $0 + 1 && Self.valid($1.name) }) else { return }
        primary = row
    }

    func fraction(at index: Int) -> Double? {
        guard let scans = entries[index]?.scans else { return nil }
        return peak == 0 ? 0 : Double(scans) / Double(peak)
    }

    static func noPrimary(_ table: BNDataStructure) -> Bool {
        table.hasObject && table.object.kind == .table && !table.object.columns.isEmpty
            && table.primaryKeyName.isEmpty && !table.indexes.contains(where: \.primary)
            && table.object.columns.allSatisfy { valid($0.name) && $0.keyPosition == 0 }
    }

    static func valid(_ name: String) -> Bool {
        !name.allSatisfy(\.isWhitespace) && !name.unicodeScalars.contains {
            $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0)
        }
    }
}

struct DataIndexActivityView: View {
    let entry: DataIndexActivity.Entry
    let fraction: Double?
    let index: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "Method \(ToolCallText.safe(entry.method))  ·  \(entry.storage)")
                .foregroundStyle(DataLook.soft)
                .accessibilityIdentifier("data.index.details.\(index)")
            ForEach(entry.keys.indices, id: \.self) { position in
                Text(verbatim: "\(position + 1).  \(ToolCallText.safe(entry.keys[position]))")
                    .font(DataLook.mono()).foregroundStyle(DataLook.soft)
                    .accessibilityIdentifier("data.index.key.\(index).\(position)")
            }
            Text(verbatim: entry.scanSummary)
                .monospacedDigit()
                .foregroundStyle(entry.scans == 0 ? DataLook.amber : DataLook.mute)
                .accessibilityIdentifier("data.index.scans.\(index)")
            if let fraction {
                GeometryReader { box in
                    Capsule().fill(DataLook.soft).frame(width: box.size.width * fraction)
                }
                .frame(height: 5)
                .background(DataLook.wash, in: Capsule())
                .help("Scans relative to the most scanned index reported for this table.")
                .accessibilityHidden(true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
