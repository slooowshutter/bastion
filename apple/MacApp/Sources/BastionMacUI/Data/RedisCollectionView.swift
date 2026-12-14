import BastionKit
import SwiftUI

struct RedisCollectionView: View {
    @ObservedObject var model: RedisBrowserModel
    let key: BNRedisKey
    @State private var filter = ""
    @State private var stacked = true
    @State private var dates = false

    nonisolated static func scoreDate(_ raw: String) -> Date? {
        guard let value = Double(raw), let ms = Int64(exactly: value) else { return nil }
        // A decimal fraction can round to a whole millisecond in Double.
        // Confirm the position of the final significant digit in the source.
        let parts = raw.split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: { $0 == "e" || $0 == "E" })
        guard let first = parts.first, let exponent = parts.count == 2 ? Int(parts[1]) : 0 else { return nil }
        let mantissa = first.drop(while: { $0 == "+" || $0 == "-" })
        guard mantissa.allSatisfy({ $0 == "." || ($0.isASCII && $0.isNumber) }) else { return nil }
        if let digit = mantissa.lastIndex(where: { $0 != "0" && $0 != "." }) {
            let point = mantissa.firstIndex(of: ".") ?? mantissa.endIndex
            let needed = mantissa.distance(from: point, to: digit) + (digit < point ? 1 : 0)
            guard exponent >= needed else { return nil }
        }
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1_000)
        return date >= .distantPast && date <= .distantFuture ? date : nil
    }

    nonisolated static func fields(_ entries: [BNRedisEntry], matching filter: String) -> [Int] {
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return Array(entries.indices) }
        return entries.indices.filter {
            RedisKeyDetail.label(entries[$0].field).localizedCaseInsensitiveContains(term)
        }
    }

    nonisolated static func magnitude(_ entries: [BNRedisEntry]) -> Double {
        entries.reduce(0) { scale, entry in
            guard let score = Double(entry.score), score.isFinite else { return scale }
            return max(scale, abs(score))
        }
    }

    var body: some View {
        let revision = model.revision
        let pairWidth = 2 * DataLook.column
        if let detail = model.detail, detail.request == key.request, detail.kind == key.kind,
           let status = model.entryProgress {
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if key.kind == "list" || key.kind == "zset" {
                    HStack(spacing: 4) {
                        order(false, revision: revision)
                        order(true, revision: revision)
                    }
                    .padding(3)
                    .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
                    .disabled(model.busy)
                    if key.kind == "zset" {
                        Toggle("Show scores as Unix milliseconds", isOn: $dates)
                            .accessibilityIdentifier("data.redis.entries.dates")
                    }
                }
                Text(verbatim: status)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.redis.entries.status")
                if let error = model.error {
                    Text(verbatim: error).foregroundStyle(DataLook.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.redis.entries.error")
                }
                if !model.busy {
                    Button(model.entryCount == nil ? "Read entries" : "Read again") {
                        model.readEntries(revision: revision)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canReadEntries)
                    .accessibilityIdentifier("data.redis.entries.read")
                }
                if model.entries.isEmpty, model.entryCount != nil, !model.busy {
                    Text("No entries returned.").accessibilityIdentifier("data.redis.entries.empty")
                }
                let entries = model.entries
                let visible = key.kind == "hash" ? Self.fields(entries, matching: filter) : Array(entries.indices)
                let scale = key.kind == "zset" ? Self.magnitude(entries) : 0
                if key.kind == "hash", !entries.isEmpty {
                    TextField("Filter loaded fields", text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("data.redis.entries.filter")
                    Text("\(visible.count) of \(entries.count) loaded fields")
                        .accessibilityIdentifier("data.redis.entries.matches")
                } else if key.kind == "set", !entries.isEmpty {
                    Text("Members in no particular order").foregroundStyle(DataLook.mute)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    // List items can repeat. The offset identifies the row even
                    // for identical binary values and equal sorted set scores.
                    ForEach(visible, id: \.self) { index in
                        row(entries[index], index: index, scale: scale)
                    }
                }
                .id(model.reverse)
                .onGeometryChange(for: Bool.self) { $0.size.width < pairWidth } action: { stacked = $0 }
                if model.busy {
                    HStack {
                        ProgressView().controlSize(.small)
                        Button("Stop waiting") { model.stop(revision: revision) }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("data.redis.entries.stop")
                    }
                } else if model.canReadMoreEntries {
                    Button("Next page") { model.moreEntries(revision: revision) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("data.redis.entries.next")
                }
            }
        }
    }

    private func order(_ reverse: Bool, revision: UUID) -> some View {
        let name: String
        if key.kind == "list" { name = reverse ? "From end" : "From start" }
        else if dates { name = reverse ? "Newest first" : "Oldest first" }
        else { name = reverse ? "Highest first" : "Lowest first" }
        return DataSegment(title: name, selected: model.reverse == reverse) {
            model.setReverse(reverse, revision: revision)
        }
        .focusable(!model.busy)
        .onKeyPress(.return) {
            guard !model.busy else { return .ignored }
            model.setReverse(reverse, revision: revision)
            return .handled
        }
        .accessibilityIdentifier(reverse ? "data.redis.entries.reverse" : "data.redis.entries.forward")
    }

    nonisolated static func position(_ kind: String, index: Int, count: UInt64?, reverse: Bool) -> String? {
        guard let count, let offset = UInt64(exactly: index), offset < count else { return nil }
        switch kind {
        case "list":
            return reverse ? "Index \(count - offset - 1) · −\(offset + 1) from end" : "Index \(offset)"
        case "zset":
            // Rank one is the highest score in either presentation.
            return "Rank \(reverse ? offset + 1 : count - offset)"
        default:
            return nil
        }
    }

    private func row(_ entry: BNRedisEntry, index: Int, scale: Double) -> some View {
        let layout = entry.hasField && !stacked
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        return layout {
            if let position = Self.position(key.kind, index: index, count: model.entryCount, reverse: model.reverse) {
                Text(verbatim: position).font(DataLook.ui(12, .medium)).monospacedDigit()
                    .accessibilityIdentifier("data.redis.entries.position.\(index)")
            }
            if entry.hasField {
                RedisEntryBytes(name: "Field", bytes: entry.field, id: "field.\(index)")
            }
            RedisEntryBytes(name: key.kind == "hash" ? "Value" : key.kind == "list" ? "Item" : "Member",
                            bytes: entry.value, id: "value.\(index)")
            if entry.hasScore {
                RedisEntryBytes(name: "Score", bytes: Data(entry.score.utf8), id: "score.\(index)")
                if dates {
                    Group {
                        if let date = Self.scoreDate(entry.score) {
                            Text(date, format: .dateTime.year().month().day().hour().minute().second()
                                .secondFraction(.fractional(3)).timeZone())
                        } else {
                            Text("Outside the date range or not a whole millisecond.")
                        }
                    }
                    .foregroundStyle(DataLook.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.redis.entries.date.\(index)")
                }
                if let score = Double(entry.score), score.isFinite {
                    ProgressView(value: scale > 0 ? abs(score) / scale : 0)
                        .tint(score < 0 ? DataLook.amber : DataLook.green)
                        .accessibilityLabel("Score magnitude relative to the loaded finite scores")
                        .accessibilityIdentifier("data.redis.entries.bar.\(index)")
                }
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
    }
}

struct RedisEntryBytes: View {
    let name: String
    let bytes: Data
    let id: String
    @State private var expanded = false

    nonisolated static func summary(_ bytes: Data) -> String {
        if bytes.count <= Limits.dataCellMaxBytes { return RedisKeyDetail.label(bytes) }
        if let text = RedisStringPreview.utf8(bytes) {
            return RedisStringPreview.escaped(RedisStringPreview.section(text, at: 0), key: true) + "…"
        }
        return RedisKeyDetail.label(bytes.prefix(Limits.dataCellMaxBytes)) + "…"
    }

    var body: some View {
        let preview = Self.summary(bytes)
        VStack(alignment: .leading, spacing: 4) {
            Button { expanded.toggle() } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        Text(verbatim: name).font(DataLook.ui(11.5, .medium))
                        Text(verbatim: "\(bytes.count) \(bytes.count == 1 ? "byte" : "bytes")").monospacedDigit()
                    }
                    .foregroundStyle(DataLook.mute)
                    Text(verbatim: preview).lineLimit(1).font(DataLook.mono()).foregroundStyle(DataLook.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityValue(Text(verbatim: preview))
            .accessibilityHint(expanded ? "Hide the full value" : "Inspect the full value")
            .accessibilityIdentifier("data.redis.entries." + id)
            if expanded {
                RedisStringInspector(preview: RedisStringPreview(bytes: bytes), detectJSON: true, prefix: "data.redis.entries." + id)
                    .padding(.vertical, 6)
            }
        }
    }
}
