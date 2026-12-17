import BastionKit
import SwiftUI

struct RedisMemorySummary {
    struct Key: Identifiable, Equatable {
        let id: Data
        let prefix: Data
        let reading: BNRedisMeasurement
        var rank = 0
    }

    struct Prefix: Identifiable {
        let id: Data
        var count = 0
        var bytes = Decimal.zero
        var index = 0
        var end: CGFloat = 0

        var label: String { id.isEmpty ? "No prefix" : RedisKeyDetail.label(id) }

        func color(in palette: [Color]) -> Color { palette[index % palette.count] }
    }

    let keys: [Key]
    let prefixes: [Prefix]
    let total: Decimal
    let missing: Int
    let unreported: Int

    init(_ measurements: [Data: BNRedisMeasurement], separator: RedisKeySeparator = .init()) {
        var sized: [Key] = []
        var groups: [Data: Prefix] = [:]
        var absent = 0
        for (name, row) in measurements {
            if row.kind == "none" { absent += 1; continue }
            guard row.hasMemoryBytes else { continue }
            let prefix = separator.first(in: name).map { Data(name[..<$0.upperBound]) } ?? Data()
            sized.append(Key(id: name, prefix: prefix, reading: row))
            groups[prefix, default: Prefix(id: prefix)].count += 1
            // Even three valid Redis sizes can exceed UInt64. Decimal holds
            // the entire bounded sample exactly, including single-byte ties.
            groups[prefix, default: Prefix(id: prefix)].bytes += Decimal(row.memoryBytes)
        }
        sized.sort {
            RedisKeyGrid.precedes($0.id, $1.id, by: $0.reading.memoryBytes, $1.reading.memoryBytes, descending: true)
        }
        var rank = 0
        for i in sized.indices {
            if i == 0 || sized[i - 1].reading.memoryBytes != sized[i].reading.memoryBytes { rank = i + 1 }
            sized[i].rank = rank
        }
        keys = sized
        var ordered = groups.values.sorted {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            return $0.id.lexicographicallyPrecedes($1.id)
        }
        total = ordered.reduce(.zero) { $0 + $1.bytes }
        // Round only the cumulative boundary for drawing. Tiny groups still
        // have exact totals and their own rows even if they share a pixel.
        var through = Decimal.zero
        for index in ordered.indices {
            ordered[index].index = index
            through += ordered[index].bytes
            if total > 0 { ordered[index].end = CGFloat(NSDecimalNumber(decimal: through / total).doubleValue) }
        }
        prefixes = ordered
        missing = absent
        unreported = measurements.count - absent - sized.count
    }

    var coverage: String {
        let reported = keys.isEmpty ? "No sizes reported" : "\(total.formatted()) B across \(keys.count.formatted()) sized \(keys.count == 1 ? "key" : "keys")"
        return "\(reported) · \(unreported.formatted()) unknown size · \(missing.formatted()) missing at read"
    }

    func prefix(at x: CGFloat, width: CGFloat) -> Prefix? {
        guard width.isFinite, x >= 0, x < width else { return nil }
        return prefixes.first { $0.end * width > x }
    }
}

struct RedisMemoryView: View {
    private enum Mode: Hashable { case keys, prefixes, map }

    let summary: RedisMemorySummary
    let canOpen: @MainActor (Data) -> Bool
    let open: @MainActor (Data) -> Void
    @State private var mode = Mode.keys
    @State private var selected: Data?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: summary.coverage)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("data.redis.memory.coverage")
            if !summary.keys.isEmpty {
                Text("Rank and share use only sizes reported at measurement.")
                    .foregroundStyle(DataLook.soft).fixedSize(horizontal: false, vertical: true)
                let group = summary.prefixes.first(where: { $0.id == selected })
                if let group {
                    Button { selected = nil } label: {
                        Label(group.label, systemImage: "chevron.left").font(DataLook.mono()).lineLimit(1)
                    }
                    .accessibilityLabel(Text(verbatim: "Show every prefix, currently \(group.label)"))
                    .accessibilityIdentifier("data.redis.memory.back")
                } else {
                    HStack {
                        DataSegment(title: "Largest keys", selected: mode == .keys) { mode = .keys }
                            .accessibilityIdentifier("data.redis.memory.largest")
                        DataSegment(title: "By prefix", selected: mode == .prefixes) { mode = .prefixes }
                            .accessibilityIdentifier("data.redis.memory.prefixes")
                        if summary.total > 0 {
                            DataSegment(title: "Map", selected: mode == .map) { mode = .map }
                                .help("Map measured bytes by prefix")
                                .accessibilityIdentifier("data.redis.memory.map")
                        }
                    }
                    if mode == .prefixes && summary.total > 0 {
                        RedisPrefixBar(summary: summary) { selected = $0 }
                    }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if let group {
                            ForEach(summary.keys.filter { $0.prefix == group.id }) { key in keyRow(key) }
                        } else if mode != .keys {
                            if mode == .map && summary.total > 0 {
                                RedisMemoryMapView(summary: summary, palette: RedisPrefixBar.palette) { selected = $0 }
                            }
                            ForEach(summary.prefixes) { group in prefixRow(group) }
                        } else {
                            ForEach(summary.keys) { key in keyRow(key) }
                        }
                    }
                }
                .id(group?.id).id(mode)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: summary.keys) { old, new in
            if mode == .map && summary.total == 0 { mode = .prefixes }
            guard let selected else { return }
            // Another batch can change every rank without replacing the sample.
            let prior = Set(old.lazy.filter { $0.prefix == selected }.map(\.id))
            if !new.contains(where: { prior.contains($0.id) }) { self.selected = nil }
        }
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
        let label = mode == .map ? "#\(group.index + 1) · \(group.label)" : group.label
        return Button { selected = group.id } label: {
            VStack(alignment: .leading, spacing: 4) {
                row(label, note)
                if let fraction {
                    ProgressView(value: fraction).tint(group.color(in: RedisPrefixBar.palette)).accessibilityHidden(true)
                }
            }
        }
        .accessibilityLabel(Text(verbatim: "\(label), \(note)"))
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

private struct RedisPrefixBar: View {
    let summary: RedisMemorySummary
    let select: (Data) -> Void
    @State private var hover: Data?

    static var palette: [Color] { [Color(Theme.style.accent), DataLook.green, DataLook.amber, DataLook.soft] }

    var body: some View {
        let groups = summary.prefixes
        let label = groups.first(where: { $0.id == hover }).map { "\($0.label) · \($0.bytes.formatted()) B" }
        let colors = Self.palette
        GeometryReader { proxy in
            Canvas { context, size in
                var left = CGFloat.zero
                for group in groups {
                    let right = group.end * size.width
                    guard right > left else { continue }
                    let rect = CGRect(x: left, y: 0, width: right - left, height: size.height)
                    context.fill(Path(rect), with: .color(group.color(in: colors)))
                    left = right
                }
            }
            .clipShape(Capsule())
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hover = summary.prefix(at: point.x, width: proxy.size.width)?.id
                case .ended: hover = nil
                }
            }
            .onTapGesture { point in
                if let group = summary.prefix(at: point.x, width: proxy.size.width) { select(group.id) }
            }
        }
        .frame(height: 10)
        .help(Text(verbatim: label ?? "Memory by prefix"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Memory by prefix")
        .accessibilityValue(Text(verbatim: "\(summary.total.formatted()) B measured in \(groups.count.formatted()) \(groups.count == 1 ? "group" : "groups")"))
        .accessibilityHint("Choose a prefix in the list to show its ranked keys.")
        .accessibilityIdentifier("data.redis.memory.shares")
    }
}
