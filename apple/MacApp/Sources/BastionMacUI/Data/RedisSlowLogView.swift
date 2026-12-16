import BastionKit
import SwiftUI

struct RedisSlowLogView: View {
    let log: RedisBrowserModel.SlowLog
    let toggle: @MainActor (UInt64) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Slow log · Whole server").font(DataLook.ui(16, .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Commands and client details are withheld.")
                    .foregroundStyle(DataLook.soft)
                    .accessibilityIdentifier("data.redis.slow.privacy")
                switch log {
                case .reading:
                    Text("Reading slow log timings…")
                        .accessibilityIdentifier("data.redis.slow.progress")
                case .failed(let message):
                    Text(verbatim: message).foregroundStyle(DataLook.red)
                        .accessibilityIdentifier("data.redis.slow.error")
                case .snapshot(let report, let date, let expanded):
                    Text("Snapshot from \(date.formatted(date: .abbreviated, time: .standard))")
                        .foregroundStyle(DataLook.soft)
                    if report.entries.isEmpty {
                        Text("The server returned no slow log entries.")
                            .accessibilityIdentifier("data.redis.slow.empty")
                    } else {
                        timings(report.entries, expanded: expanded)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .monospacedDigit()
        }
    }

    private func timings(_ entries: [BNRedisSlowEntry], expanded: UInt64?) -> some View {
        let longest = entries.lazy.map(\.durationUs).max() ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            if entries.count == Limits.dataPageRows {
                Text("Showing the latest \(entries.count) entries. Older entries may be missing.")
                    .foregroundStyle(DataLook.amber)
                    .accessibilityIdentifier("data.redis.slow.limit")
            }
            Text("Newest first. Bars compare each duration with the longest one shown.")
                .foregroundStyle(DataLook.soft)
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(entries, id: \.id) { entry in
                    row(entry, longest: longest, expanded: expanded == entry.id)
                }
            }
        }
    }

    private func row(_ entry: BNRedisSlowEntry, longest: UInt64, expanded: Bool) -> some View {
        let time = Date(timeIntervalSince1970: TimeInterval(entry.unixSeconds))
        let raw = "\(entry.unixSeconds) Unix seconds"
        let when = time <= .distantFuture ? time.formatted(date: .abbreviated, time: .standard) : raw
        let duration = entry.durationUs.formatted()
        let took = entry.durationUs == 1 ? "1 microsecond" : "\(duration) microseconds"
        let fraction = longest == 0 ? 0 : Double(entry.durationUs) / Double(longest)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                toggle(entry.id)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(DataLook.ui(11, .semibold)).foregroundStyle(DataLook.soft)
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(verbatim: "#\(entry.id)").font(DataLook.mono())
                                Text(verbatim: when).foregroundStyle(DataLook.soft)
                                Spacer(minLength: 0)
                                Text(verbatim: "\(duration) µs")
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: "#\(entry.id)").font(DataLook.mono())
                                Text(verbatim: when).foregroundStyle(DataLook.soft)
                                Text(verbatim: "\(duration) µs")
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    GeometryReader { bounds in
                        Capsule().fill(DataLook.soft).frame(width: bounds.size.width * fraction)
                    }
                    .frame(height: 5)
                    .background(DataLook.line, in: Capsule())
                    .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "Entry \(entry.id), \(when), \(took)"))
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows or hides the precise timing for this entry.")
            .accessibilityIdentifier("data.redis.slow.row.\(entry.id)")
            if expanded {
                let stamp = time <= .distantFuture ? "\(when) · \(raw)" : raw
                Text(verbatim: "Entry \(entry.id)\nTook \(took)\nAt \(stamp)")
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8).padding(.bottom, 8)
                    .accessibilityIdentifier("data.redis.slow.detail.\(entry.id)")
            }
        }
        .background(expanded ? DataLook.selected : DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
    }
}
