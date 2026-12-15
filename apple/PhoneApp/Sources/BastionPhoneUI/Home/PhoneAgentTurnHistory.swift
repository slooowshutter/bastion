import BastionKit
import SwiftUI

struct PhoneAgentTurnHistory: View {
    let report: RecentTurnHistory
    let clock: PhoneModel.HostClock
    let close: @MainActor () -> Void
    @Environment(\.timeZone) private var zone

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
            HStack {
                Text("Recent recorded turns").font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done", action: close)
                    .fixedSize()
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .accessibilityIdentifier("inspect.history.done")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                    if report.hasEarlierEvents {
                        Text("Earlier events aren’t included.")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("inspect.history.clipped")
                    }
                    if report.turns.isEmpty {
                        Text("No complete turns in the latest recorded events.")
                            .accessibilityIdentifier("inspect.history.empty")
                    }
                    ForEach(report.turns.reversed(), id: \.startedSeq) { turn in
                        Divider()
                        row(turn)
                    }
                }
                .font(.subheadline)
                .lineLimit(nil)
            }
        }
        .padding()
    }

    private func row(_ turn: BNRecordedTurn) -> some View {
        var style = Date.FormatStyle(date: .abbreviated, time: .standard)
        style.timeZone = zone
        func local(_ ms: UInt64) -> String {
            Date(timeIntervalSince1970: Double(ms) / 1000 - clock.offset).formatted(style)
        }

        // Keep the Mac's optional reported duration separate from the event interval.
        let end = turn.outcome
        var status = end
        status.clearDurationMs()
        let title = status.outcomeLine ?? "Outcome unavailable"
        let start = "Started \(local(turn.startedMs))"
        let finish = "Ended \(local(end.completedMs))"
        func duration(_ ms: UInt64) -> String {
            WorkspaceBreakdown.groupedDuration(ms, exact: false) ?? ChatRows.duration(0)
        }
        let elapsed = "Elapsed \(duration(end.completedMs - turn.startedMs)) including waits"
        let reported = end.hasDurationMs ? "Reported \(duration(end.durationMs))" : "Duration not reported"
        return VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            Text(verbatim: title).fontWeight(.semibold)
            Text(verbatim: start)
            Text(verbatim: finish)
            Text(verbatim: elapsed)
            Text(verbatim: reported).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [title, start, finish, elapsed, reported].joined(separator: ", ")))
        .accessibilityIdentifier("inspect.history.turn")
    }
}
