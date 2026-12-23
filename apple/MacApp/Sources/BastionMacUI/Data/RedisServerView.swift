import BastionKit
import SwiftUI

struct RedisServerView: View {
    @ObservedObject var model: RedisBrowserModel
    @Binding var showingMemory: Bool

    var body: some View {
        let revision = model.revision
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { model.closeServer(revision: revision) } label: {
                    Label("Back to keys", systemImage: "chevron.left")
                }
                .accessibilityIdentifier("data.redis.server.back")
                Spacer(minLength: 0)
                if model.busy {
                    Button("Stop waiting") { model.stop(revision: revision) }
                        .accessibilityIdentifier("data.redis.server.stop")
                } else if model.slowLog != nil {
                    Button("Refresh log", systemImage: "arrow.clockwise") { model.readSlowLog(revision: revision) }
                        .accessibilityIdentifier("data.redis.slow.refresh")
                } else {
                    Button { model.readServer(revision: revision) } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.selected == nil)
                    .accessibilityIdentifier("data.redis.server.refresh")
                }
            }
            if let source = model.selected {
                HStack(alignment: .firstTextBaseline) {
                    DataTagMark(tag: source.tag).fixedSize()
                    Text(verbatim: RedisBrowserView.endpoint(source))
                        .font(DataLook.mono()).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.redis.server.target")
                }
                let origin = DataSourceLabel.source(source.source)
                Text(verbatim: origin).font(DataLook.mono())
                    .lineLimit(1).truncationMode(.middle).help(origin)
                    .accessibilityIdentifier("data.redis.server.origin")
                Text("This browser only sends read commands to Redis.")
                    .foregroundStyle(DataLook.soft).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.redis.server.policy")
                if model.slowLog != nil {
                    Button("Server figures", systemImage: "chevron.left") {
                        model.closeSlowLog(revision: revision)
                    }
                    .accessibilityIdentifier("data.redis.slow.back")
                } else if !model.busy {
                    Button("Slow log", systemImage: "clock") { model.readSlowLog(revision: revision) }
                        .help("Read the most recent slow request timings across this server")
                        .accessibilityIdentifier("data.redis.slow.read")
                    measuredKeys(source, revision: revision)
                }
            }
            Divider()
            if let log = model.slowLog {
                RedisSlowLogView(log: log) { id in
                    Task { await model.toggleSlowEntry(id, revision: revision) }
                }
            } else if model.busy {
                Text(verbatim: model.progress ?? "Reading server figures…")
                    .accessibilityIdentifier("data.redis.server.status")
            } else if let error = model.error {
                Text(verbatim: error).foregroundStyle(DataLook.red)
                    .accessibilityIdentifier("data.redis.server.error")
            } else if let facts = model.serverFacts, let at = model.serverReadAt,
                      let source = model.selected, facts.target.sourceID.utf8.elementsEqual(source.sourceID.utf8) {
                Text("Whole server · Snapshot from \(at.formatted(date: .abbreviated, time: .standard))")
                    .foregroundStyle(DataLook.soft)
                    .accessibilityIdentifier("data.redis.server.status")
                ScrollView {
                    let choices = Dictionary(grouping: model.serverSources) { UInt64($0.database) }
                    RedisServerSnapshot(facts: facts, sources: choices) { choice in
                        Task { await model.selectServerSource(choice, revision: revision) }
                    }
                }
                .id(at)
            } else {
                Text("Server figures are unavailable. Check the connection before refreshing.")
                    .foregroundStyle(DataLook.amber)
                    .accessibilityIdentifier("data.redis.server.status")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .font(DataLook.ui()).foregroundStyle(DataLook.text)
        .onDisappear { model.closeSlowLog(revision: revision) }
    }

    private func measuredKeys(_ source: BNRedisSource, revision: UUID) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Loaded keys in db\(source.database)").font(DataLook.ui(14, .semibold))
                .accessibilityAddTraits(.isHeader)
            if model.measurements.isEmpty {
                Text(verbatim: measurementHelp)
                    .foregroundStyle(DataLook.soft).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.redis.server.measureHelp")
            } else {
                Text(verbatim: RedisMemorySummary(model.measurements, separator: model.separator).coverage)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.redis.server.measured")
                Button("View measured memory") {
                    Task {
                        if await model.returnToMeasurements(for: source, revision: revision) {
                            showingMemory = true
                        }
                    }
                }
                .accessibilityIdentifier("data.redis.server.viewMemory")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
    }

    private var measurementHelp: String {
        if model.keys.isEmpty {
            return "Back in Keys, choose Run to load a batch, then Measure to compare sizes."
        }
        if model.keys.count == model.oversizedCount {
            return "All loaded key names are too long to measure. Try a different filter in Keys."
        }
        return "Back in Keys, choose Measure to compare the loaded keys. Run starts a new scan."
    }
}

struct RedisServerSnapshot: View {
    let facts: BNRedisServerFacts
    var sources: [UInt64: [BNRedisSource]] = [:]
    var select: (@MainActor (BNRedisSource) -> Void)?

    private static let unknown = "Not reported"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: product).font(DataLook.ui(16, .semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("data.redis.server.product")
            line("Uptime", facts.hasUptimeSeconds ? Self.duration(facts.uptimeSeconds) : nil, "uptime")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: DataLook.sidebar), spacing: 12, alignment: .topLeading)]) {
                panel("Memory") { memory }
                panel("Activity") { activity }
                panel("Clients") {
                    line("Connected", facts.hasConnectedClients ? Self.count(facts.connectedClients) : nil, "clients")
                    line("Limit", facts.hasClientLimit ? Self.count(facts.clientLimit) : nil, "clientLimit")
                    line("Blocked", facts.hasBlockedClients ? Self.count(facts.blockedClients) : nil, "blocked")
                }
            }
            heading("Keys by database")
            if !sources.isEmpty {
                Text("Switching source clears the current scan. Choose Run to read keys from the new source.")
                    .foregroundStyle(DataLook.soft).fixedSize(horizontal: false, vertical: true)
            }
            if facts.databases.isEmpty {
                Text("No databases reported").foregroundStyle(DataLook.soft)
                    .accessibilityIdentifier("data.redis.server.databases")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(facts.databases, id: \.database) { database in
                        databaseRow(database)
                    }
                }
            }
        }
        .font(DataLook.ui()).monospacedDigit()
        .foregroundStyle(DataLook.text)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func heading(_ title: String) -> some View {
        Text(verbatim: title).font(DataLook.ui(14, .semibold)).accessibilityAddTraits(.isHeader)
    }

    private func panel(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(title)
            content()
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
    }

    private func line(_ title: String, _ value: String?, _ id: String) -> some View {
        Text(verbatim: "\(title) · \(value ?? Self.unknown)")
            .foregroundStyle(value == nil ? DataLook.soft : DataLook.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("data.redis.server." + id)
    }

    @ViewBuilder private var memory: some View {
        let used = facts.usedBytes, limit = facts.limitBytes
        line("Used", facts.hasUsedBytes ? Self.bytes(used) : nil, "memory")
        line("Limit", facts.hasLimitBytes ? (limit == 0 ? "No limit set" : Self.bytes(limit)) : nil, "limit")
        line("Peak", facts.hasPeakBytes ? Self.bytes(facts.peakBytes) : nil, "peak")
        if facts.hasUsedBytes, facts.hasLimitBytes, limit > 0 {
            if used > limit {
                Text(verbatim: "\(Self.bytes(used - limit)) over limit").foregroundStyle(DataLook.amber)
                    .accessibilityIdentifier("data.redis.server.utilization")
                Capsule().fill(DataLook.amber).frame(height: 6).accessibilityHidden(true)
            } else {
                let peak = facts.hasPeakBytes && facts.peakBytes <= limit ? Double(facts.peakBytes) / Double(limit) : nil
                meter(used, limit - used, "of limit used", "utilization", peak: peak)
            }
        }
        line("Eviction", Self.policy(facts.evictionPolicy), "policy")
    }

    @ViewBuilder private var activity: some View {
        line("Commands per second", facts.hasCommandsPerSecond ? Self.count(facts.commandsPerSecond) : nil, "commands")
        line("Hits", facts.hasHits ? Self.count(facts.hits) : nil, "hits")
        line("Misses", facts.hasMisses ? Self.count(facts.misses) : nil, "misses")
        if facts.hasHits && facts.hasMisses {
            if facts.hits > 0 || facts.misses > 0 {
                meter(facts.hits, facts.misses, "of reads found a key", "rate")
            } else {
                Text("No reads reported").accessibilityIdentifier("data.redis.server.rate")
            }
        } else {
            line("Hit rate", nil, "rate")
        }
    }

    private func databaseRow(_ database: BNRedisDatabaseFacts) -> some View {
        let id = "db\(database.database)"
        return VStack(alignment: .leading, spacing: 6) {
            Divider()
            line(id, database.keys == 0 ? "Empty" : "\(Self.count(database.keys)) \(database.keys == 1 ? "key" : "keys")", id)
            if database.keys > 0, database.keys >= database.expiring {
                meter(database.expiring, database.keys - database.expiring,
                      "with expiry (\(Self.count(database.expiring)))", id + ".expiry")
                if database.expiring > 0 {
                    let ms = database.averageTtlMs
                    line("Average time left", database.hasAverageTtlMs && ms > 0
                         ? Self.duration(ms / 1000, milliseconds: ms % 1000) : nil, id + ".average")
                }
            }
            if let select {
                ForEach(sources[database.database] ?? [], id: \.sourceID) { source in
                    let origin = DataSourceLabel.source(source.source)
                    Button { select(source) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Label("Switch source · \(id)", systemImage: "arrow.right").foregroundStyle(.tint)
                                DataTagMark(tag: source.tag).fixedSize()
                            }
                            Text(verbatim: origin).font(DataLook.mono())
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8).background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "Switch source to \(id), \(DataTagMark.name(source.tag)), \(origin)"))
                    .accessibilityIdentifier("data.redis.server.switch." + source.sourceID)
                }
            }
        }
    }

    private func meter(_ part: UInt64, _ rest: UInt64, _ title: String, _ id: String, peak: Double? = nil) -> some View {
        // Only positive totals reach here. Hits plus misses may exceed UInt64.
        let fraction = Double(part) / (Double(part) + Double(rest))
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "\(Self.percent(fraction, part: part, rest: rest)) \(title)")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("data.redis.server." + id)
            GeometryReader { box in
                Capsule().fill(DataLook.soft).frame(width: box.size.width * fraction)
                if let peak {
                    Rectangle().fill(DataLook.text).frame(width: 2, height: 10)
                        .offset(x: max(0, box.size.width - 2) * peak, y: -2)
                }
            }
            .frame(height: 6).background(DataLook.line, in: Capsule())
            .accessibilityHidden(true)
        }
    }

    private static func percent(_ fraction: Double, part: UInt64, rest: UInt64) -> String {
        if part > 0 && fraction < 0.001 { return "Less than 0.1%" }
        if rest > 0 && fraction > 0.999 { return "Over 99.9%" }
        return fraction.formatted(.percent.precision(.fractionLength(0...1)))
    }

    private var product: String {
        if let version = Self.version(facts.valkeyVersion) { return "Valkey \(version)" }
        if let version = Self.version(facts.redisVersion) { return "Redis \(version)" }
        return "Server version not reported"
    }

    private static func version(_ text: String) -> String? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ part in
            guard let number = UInt64(part) else { return false }
            return String(number).utf8.elementsEqual(part.utf8)
        }) else { return nil }
        return parts.joined(separator: ".")
    }

    static func policy(_ name: String) -> String? {
        switch name {
        case "noeviction": "noeviction · Refuse writes that need more memory."
        case "allkeys-lru": "allkeys-lru · Remove less recently used keys."
        case "allkeys-lfu": "allkeys-lfu · Remove less frequently used keys."
        case "allkeys-random": "allkeys-random · Remove random keys."
        case "volatile-lru": "volatile-lru · Remove less recently used keys with an expiry."
        case "volatile-lfu": "volatile-lfu · Remove less frequently used keys with an expiry."
        case "volatile-random": "volatile-random · Remove random keys with an expiry."
        case "volatile-ttl": "volatile-ttl · Remove keys closest to expiry."
        default: nil
        }
    }

    private static func count(_ value: UInt64) -> String {
        value <= UInt64(Int64.max) ? value.formatted() : String(value)
    }

    private static func bytes(_ value: UInt64) -> String {
        guard value > 0 else { return "0 bytes" }
        guard value <= UInt64(Int64.max) else { return "\(value) bytes" }
        return DataStorageBreakdown.size(value)
    }

    private static func duration(_ seconds: UInt64, milliseconds: UInt64 = 0) -> String {
        var units: [String] = []
        if seconds >= 86400 { units.append("\((seconds / 86400).formatted()) d") }
        if seconds / 3600 % 24 > 0 { units.append("\(seconds / 3600 % 24) h") }
        if seconds / 60 % 60 > 0 { units.append("\(seconds / 60 % 60) min") }
        if seconds % 60 > 0 { units.append("\(seconds % 60) s") }
        if milliseconds > 0 { units.append("\(milliseconds) ms") }
        return units.isEmpty ? "0 s" : units.joined(separator: " ")
    }
}
