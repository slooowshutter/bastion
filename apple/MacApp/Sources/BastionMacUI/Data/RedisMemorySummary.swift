import BastionKit
import SwiftUI

struct RedisMemorySummary {
    struct Key: Identifiable {
        let id: Data
        let prefix: Data
        let reading: BNRedisMeasurement
        var rank = 0
    }

    struct Prefix: Identifiable {
        let id: Data
        var count = 0
        var bytes = Decimal.zero

        var label: String { id.isEmpty ? "No prefix" : RedisKeyDetail.label(id) }
    }

    let keys: [Key]
    let prefixes: [Prefix]
    let total: Decimal
    let missing: Int
    let unreported: Int

    init(_ measurements: [Data: BNRedisMeasurement]) {
        var sized: [Key] = []
        var groups: [Data: Prefix] = [:]
        var absent = 0
        for (name, row) in measurements {
            if row.kind == "none" { absent += 1; continue }
            guard row.hasMemoryBytes else { continue }
            let prefix = name.firstIndex(of: UInt8(ascii: ":")).map { Data(name[...$0]) } ?? Data()
            sized.append(Key(id: name, prefix: prefix, reading: row))
            groups[prefix, default: Prefix(id: prefix)].count += 1
            // Even three valid Redis sizes can exceed UInt64. Decimal holds
            // the entire bounded sample exactly, including single-byte ties.
            groups[prefix, default: Prefix(id: prefix)].bytes += Decimal(row.memoryBytes)
        }
        sized.sort {
            if $0.reading.memoryBytes != $1.reading.memoryBytes { return $0.reading.memoryBytes > $1.reading.memoryBytes }
            return $0.id.lexicographicallyPrecedes($1.id)
        }
        var rank = 0
        for i in sized.indices {
            if i == 0 || sized[i - 1].reading.memoryBytes != sized[i].reading.memoryBytes { rank = i + 1 }
            sized[i].rank = rank
        }
        keys = sized
        prefixes = groups.values.sorted {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            return $0.id.lexicographicallyPrecedes($1.id)
        }
        total = groups.values.reduce(.zero) { $0 + $1.bytes }
        missing = absent
        unreported = measurements.count - absent - sized.count
    }

    var coverage: String {
        let reported = keys.isEmpty ? "No sizes reported" : "\(total.formatted()) B across \(keys.count.formatted()) sized \(keys.count == 1 ? "key" : "keys")"
        return "\(reported) · \(unreported.formatted()) unknown size · \(missing.formatted()) missing at read"
    }
}

struct RedisMemoryView: View {
    let summary: RedisMemorySummary
    let canOpen: @MainActor (Data) -> Bool
    let open: @MainActor (Data) -> Void
    @State private var byPrefix = false
    @State private var selected: Data?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: summary.coverage)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("data.redis.memory.coverage")
            if !summary.keys.isEmpty {
                Text("Rank and share use only sizes reported at measurement.")
                    .foregroundStyle(DataLook.soft).fixedSize(horizontal: false, vertical: true)
                if let group = summary.prefixes.first(where: { $0.id == selected }) {
                    Button { selected = nil } label: {
                        Label(group.label, systemImage: "chevron.left").font(DataLook.mono()).lineLimit(1)
                    }
                    .accessibilityLabel(Text(verbatim: "Show every prefix, currently \(group.label)"))
                    .accessibilityIdentifier("data.redis.memory.back")
                } else {
                    HStack {
                        DataSegment(title: "Largest keys", selected: !byPrefix) { byPrefix = false }
                            .accessibilityIdentifier("data.redis.memory.largest")
                        DataSegment(title: "By prefix", selected: byPrefix) { byPrefix = true }
                            .accessibilityIdentifier("data.redis.memory.prefixes")
                    }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if let selected {
                            ForEach(summary.keys.filter { $0.prefix == selected }) { key in keyRow(key) }
                        } else if byPrefix {
                            ForEach(summary.prefixes) { group in prefixRow(group) }
                        } else {
                            ForEach(summary.keys) { key in keyRow(key) }
                        }
                    }
                }
                .id(selected)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func keyRow(_ key: RedisMemorySummary.Key) -> some View {
        let label = RedisKeyDetail.label(key.id)
        let note = RedisMeasurementView.note(key.reading)
        return Button { open(key.id) } label: {
            HStack(alignment: .firstTextBaseline) {
                Text("#\(key.rank)").monospacedDigit().foregroundStyle(DataLook.soft)
                row(label, note)
            }
        }
        .disabled(!canOpen(key.id))
        .accessibilityLabel(Text(verbatim: "Rank \(key.rank), \(label), \(note)"))
        .accessibilityIdentifier("data.redis.memory.key")
    }

    private func prefixRow(_ group: RedisMemorySummary.Prefix) -> some View {
        let fraction = summary.total > 0 ? NSDecimalNumber(decimal: group.bytes / summary.total).doubleValue : nil
        let share = fraction.map { " · " + $0.formatted(.percent.precision(.significantDigits(1...3))) } ?? ""
        let note = "\(group.count.formatted()) \(group.count == 1 ? "key" : "keys") · \(group.bytes.formatted()) B" + share
        return Button { selected = group.id } label: {
            VStack(alignment: .leading, spacing: 4) {
                row(group.label, note)
                if let fraction { ProgressView(value: fraction).accessibilityHidden(true) }
            }
        }
        .accessibilityLabel(Text(verbatim: "\(group.label), \(note)"))
        .accessibilityIdentifier("data.redis.memory.prefix")
    }

    private func row(_ label: String, _ note: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: label).font(DataLook.mono()).lineLimit(1).truncationMode(.middle)
                Text(verbatim: note).foregroundStyle(DataLook.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(DataLook.mute)
        }
        .contentShape(Rectangle())
    }
}
