import BastionKit
import SwiftUI

struct DataStorageBreakdown {
    struct Index: Identifiable {
        let id: Int
        let name: String
        let bytes: UInt64
        let fraction: Double?
    }

    let total: UInt64
    let table: UInt64
    let indexes: UInt64
    let other: UInt64
    let measured: [Index]
    let complete: Bool

    static func measuredTotal(_ source: BNDataStructure) -> UInt64? {
        guard source.hasSize_p, source.totalBytes <= UInt64(Int64.max),
              source.tableBytes <= source.totalBytes,
              source.indexBytes <= source.totalBytes - source.tableBytes else { return nil }
        return source.totalBytes
    }

    init?(_ source: BNDataStructure, activity: DataIndexActivity) {
        guard let bytes = Self.measuredTotal(source) else { return nil }
        total = bytes
        table = source.tableBytes
        indexes = source.indexBytes
        // PostgreSQL's total includes storage outside the main table and its indexes.
        other = total - table - indexes
        var remaining = indexes
        var rows: [Index] = []
        for (id, index) in source.indexes.enumerated() {
            guard let bytes = activity.entries[id]?.bytes else { continue }
            guard bytes <= remaining else {
                measured = []
                complete = false
                return
            }
            remaining -= bytes
            let fraction = indexes == 0 ? nil : Double(bytes) / Double(indexes)
            rows.append(Index(id: id, name: ToolCallText.safe(index.name), bytes: bytes, fraction: fraction))
        }
        measured = rows.sorted { $0.bytes > $1.bytes }
        complete = rows.count == source.indexes.count && source.indexActivity.count == rows.count
    }

    var largest: Index? {
        guard complete, let first = measured.first, first.bytes > 0,
              measured.dropFirst().first?.bytes != first.bytes else { return nil }
        return first
    }

    static func connectionName(_ name: String?) -> String? {
        guard let name, DataIndexActivity.valid(name), !ToolCallText.sensitive(name),
              !name.contains("://"), !name.contains("@") else { return nil }
        return name
    }

    static func size(_ bytes: UInt64) -> String {
        if let value = Int64(exactly: bytes) {
            return ByteCountFormatter.string(fromByteCount: value, countStyle: .memory)
        }
        return "Unavailable"
    }
}

struct DataStorageView: View {
    let report: DataStorageBreakdown
    let connection: String?

    private var heading: String {
        let place = DataStorageBreakdown.connectionName(connection).map { ", on " + $0 } ?? ""
        return DataStorageBreakdown.size(report.total) + " on disk" + place
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: heading).font(DataLook.ui(14, .medium))
                .accessibilityIdentifier("data.storage.total")
            if report.total > 0 {
                GeometryReader { box in
                    HStack(spacing: 0) {
                        DataLook.soft.frame(width: box.size.width * CGFloat(report.table) / CGFloat(report.total))
                        DataLook.faint.frame(width: box.size.width * CGFloat(report.indexes) / CGFloat(report.total))
                    }
                }
                .frame(height: 8).background(DataLook.wash).clipShape(Capsule())
                .accessibilityHidden(true)
            }
            HStack(spacing: 20) {
                Text("Table   \(DataStorageBreakdown.size(report.table))")
                Text("Indexes   \(DataStorageBreakdown.size(report.indexes))")
                if report.other > 0 { Text("Other   \(DataStorageBreakdown.size(report.other))") }
            }
            .foregroundStyle(DataLook.soft)
            if let largest = report.largest {
                Text(verbatim: "The largest index is \(largest.name) at \(DataStorageBreakdown.size(largest.bytes)).")
                    .accessibilityIdentifier("data.storage.largest")
            }
            if !report.measured.isEmpty {
                Text("Share of index storage")
                    .font(DataLook.ui(14, .medium))
                ForEach(report.measured) { row in
                    VStack(alignment: .leading) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: row.name).font(DataLook.mono()).textSelection(.enabled)
                            Spacer()
                            Text(verbatim: details(row)).monospacedDigit().foregroundStyle(DataLook.soft)
                        }
                        if let fraction = row.fraction {
                            ProgressView(value: fraction).accessibilityHidden(true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("data.storage.index.\(row.id)")
                    .help("\(row.bytes.formatted()) bytes")
                }
                if !report.complete {
                    Text("Only indexes with measured sizes are shown.").foregroundStyle(DataLook.mute)
                }
            }
        }
    }

    private func details(_ row: DataStorageBreakdown.Index) -> String {
        let size = DataStorageBreakdown.size(row.bytes)
        guard let fraction = row.fraction else { return size }
        return size + "  ·  " + fraction.formatted(.percent.precision(.significantDigits(1...3)))
    }
}
