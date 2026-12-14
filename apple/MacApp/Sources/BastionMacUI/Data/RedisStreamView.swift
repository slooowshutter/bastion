import BastionKit
import SwiftUI

struct RedisStreamView: View {
    @ObservedObject var model: RedisBrowserModel
    let key: BNRedisKey
    @State private var opened: BNRedisStreamId?
    @State private var width: CGFloat = 0

    nonisolated static func identifier(_ id: BNRedisStreamId) -> String {
        "\(id.milliseconds)-\(id.sequence)"
    }

    nonisolated static func created(_ id: BNRedisStreamId) -> String? {
        guard id.milliseconds != 0 || id.sequence != 0 else { return nil }
        // Format whole seconds first. Rounding a floating timestamp can change the last digit.
        let date = Date(timeIntervalSince1970: TimeInterval(id.milliseconds / 1_000))
        guard date <= .distantFuture else { return nil }
        let utc = date.ISO8601Format().dropLast().replacingOccurrences(of: "T", with: " ")
        return utc + String(format: ".%03llu UTC", id.milliseconds % 1_000)
    }

    nonisolated static func sameFields(_ entries: [BNRedisStreamEntry]) -> Bool {
        guard let first = entries.first, !first.fields.isEmpty else { return false }
        // Field names can repeat and visually identical strings can have different bytes.
        return entries.dropFirst().allSatisfy { entry in
            entry.fields.elementsEqual(first.fields, by: { $0.name == $1.name })
        }
    }

    var body: some View {
        let revision = model.revision
        if key.kind == "stream", let detail = model.detail, detail.request == key.request, detail.kind == key.kind {
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if let status = model.streamProgress {
                    Text(verbatim: status).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.redis.entries.status")
                }
                if let error = model.error {
                    Text(verbatim: error).foregroundStyle(DataLook.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.redis.entries.error")
                }
                controls(revision)
                if model.streamRead {
                    groups(model.streamGroups)
                    messages(model.streamEntries)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
    }

    private func controls(_ revision: UUID) -> some View {
        HStack {
            if model.busy {
                ProgressView().controlSize(.small)
                Button("Stop waiting") { model.stop(revision: revision) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("data.redis.entries.stop")
            } else {
                Button(model.streamRead ? "Refresh" : "Read stream") {
                    opened = nil
                    model.readStream(revision: revision)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canReadStream)
                .accessibilityIdentifier("data.redis.entries.read")
                if model.canReadMoreStream {
                    Button("Load more") { model.moreStream(revision: revision) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("data.redis.entries.next")
                }
            }
        }
    }

    @ViewBuilder private func groups(_ values: [BNRedisStreamGroup]) -> some View {
        Text("Consumer groups").font(DataLook.ui(13, .semibold)).foregroundStyle(DataLook.text)
        if values.isEmpty {
            Text("No consumer groups returned.").accessibilityIdentifier("data.redis.entries.noGroups")
        } else {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(values.indices, id: \.self) { index in
                    group(values[index], index: index)
                }
            }
        }
    }

    private func group(_ value: BNRedisStreamGroup, index: Int) -> some View {
        let id = "stream.group.\(index)"
        let lag = value.lag == 0 ? "Up to date" : "\(value.lag) \(value.lag == 1 ? "entry" : "entries") behind"
        let counts = "\(value.consumers) \(value.consumers == 1 ? "consumer" : "consumers") · \(value.pending) not confirmed"
        return VStack(alignment: .leading, spacing: 4) {
            RedisEntryBytes(name: "Group", bytes: value.name, id: id)
            Text(verbatim: counts)
                .accessibilityIdentifier("data.redis.entries." + id + ".counts")
            Text(verbatim: value.hasLag ? lag : "Lag unknown")
                .foregroundStyle(!value.hasLag ? DataLook.mute : value.lag == 0 ? DataLook.green : DataLook.amber)
                .accessibilityIdentifier("data.redis.entries." + id + ".lag")
            Text(verbatim: "Last delivered ID " + Self.identifier(value.lastDelivered))
                .accessibilityIdentifier("data.redis.entries." + id + ".last")
            if let time = Self.created(value.lastDelivered) {
                Text(verbatim: "Message created " + time)
                    .accessibilityIdentifier("data.redis.entries." + id + ".created")
            }
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func messages(_ entries: [BNRedisStreamEntry]) -> some View {
        Text("Newest entries first").font(DataLook.ui(13, .semibold)).foregroundStyle(DataLook.text)
        if let first = entries.first {
            let needed = DataLook.sidebar + CGFloat(first.fields.count) * DataLook.column
            let columns = width >= needed && Self.sameFields(entries)
            if columns {
                HStack(spacing: 0) {
                    Text("ID and creation time").frame(width: DataLook.sidebar, alignment: .leading)
                    ForEach(first.fields.indices, id: \.self) { index in
                        cell(first.fields[index].name)
                            .accessibilityIdentifier("data.redis.entries.stream.column.\(index)")
                    }
                }
                .foregroundStyle(DataLook.mute)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries.indices, id: \.self) { index in
                    row(entries[index], index: index, columns: columns)
                }
            }
        } else {
            Text("No entries returned.").accessibilityIdentifier("data.redis.entries.empty")
        }
    }

    private func cell(_ bytes: Data) -> some View {
        Text(verbatim: RedisEntryBytes.summary(bytes))
            .font(DataLook.mono()).lineLimit(1).padding(.trailing, 8)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ entry: BNRedisStreamEntry, index: Int, columns: Bool) -> some View {
        let expanded = opened == entry.id
        let identifier = Self.identifier(entry.id)
        let time = Self.created(entry.id) ?? "Creation time unavailable"
        let count = "\(entry.fields.count) \(entry.fields.count == 1 ? "field" : "fields")"
        return VStack(alignment: .leading, spacing: 8) {
            Button { opened = expanded ? nil : entry.id } label: {
                HStack(alignment: .top, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: identifier).font(DataLook.mono()).foregroundStyle(DataLook.text)
                            Text(verbatim: time).monospacedDigit()
                            if !columns, let first = entry.fields.first {
                                Text(verbatim: count + " · " + RedisEntryBytes.summary(first.name)
                                     + " = " + RedisEntryBytes.summary(first.value))
                                    .font(DataLook.mono()).lineLimit(1)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: columns ? DataLook.sidebar : nil, alignment: .leading)
                    if columns {
                        ForEach(entry.fields.indices, id: \.self) { i in cell(entry.fields[i].value) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "Entry \(identifier) · \(count)"))
            .accessibilityValue(Text(verbatim: time))
            .accessibilityHint(expanded ? "Hide fields" : "Show all fields")
            .accessibilityIdentifier("data.redis.entries.stream.row.\(index)")
            if expanded {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(entry.fields.indices, id: \.self) { i in
                        pair(entry.fields[i], row: index, index: i)
                    }
                }
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
    }

    private func pair(_ field: BNRedisStreamField, row: Int, index: Int) -> some View {
        let layout = width >= 2 * DataLook.column
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        return layout {
            RedisEntryBytes(name: "Field \(index + 1)", bytes: field.name, id: "stream.field.\(row).\(index)")
            RedisEntryBytes(name: "Value", bytes: field.value, id: "stream.value.\(row).\(index)")
        }
    }
}
