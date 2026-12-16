import SwiftUI

struct HabitBoardDetail: View {
    let row: HabitRow
    let checked: UInt64
    var revision = ""
    let action: (BNChangeHabit.OneOf_Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: row.name).font(.headline)
            Text(verbatim: "\(HabitRow.cadence) · \(row.projectName)").foregroundStyle(.secondary)
            if row.project == nil {
                Text("The original project is unavailable. You can still read past reports.")
            }
            ViewThatFits(in: .horizontal) {
                HStack { actions }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading) { actions }
            }
            HabitBrief(note: row.habit.task.note)
                .id(briefID)
            Divider()
            Text("Last runs").font(.headline)
            if let latest = row.habit.history.first {
                report(latest)
                ForEach(row.habit.history.indices.dropFirst(), id: \.self) { index in
                    let run = row.habit.history[index]
                    DisclosureGroup {
                        report(run)
                    } label: {
                        Text(verbatim: Self.completedSummary(run))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // Runs have no ID and can share timestamps. Indices are stable only within one history.
                .id(historyID)
            } else {
                Text("No reports yet.").foregroundStyle(.secondary)
            }
            Divider()
            Text("Upcoming").font(.headline)
            if let upcomingMessage {
                Text(verbatim: upcomingMessage).foregroundStyle(.secondary)
            } else {
                ForEach(row.slots, id: \.self) { at in
                    time(at)
                }
            }
            Divider()
            Button("Remove habit", role: .destructive) { action(.remove(row.id)) }
                .accessibilityIdentifier("habits.remove")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    struct BriefID: Hashable {
        let habitID: String
        let createdMs: UInt64
        let revision: String
    }

    var briefID: BriefID {
        BriefID(habitID: row.id, createdMs: row.habit.createdMs, revision: revision)
    }

    struct HistoryID: Hashable {
        let habitID: String
        let createdMs: UInt64
        let runs: [BNHabitRun]
    }

    var historyID: HistoryID {
        HistoryID(habitID: row.id, createdMs: row.habit.createdMs, runs: row.habit.history)
    }

    static func summary(_ run: BNHabitRun) -> String {
        let origin = run.manual ? "Manual report" : "Weekly report"
        let unit = run.calls == 1 ? "tool call" : "tool calls"
        return "\(origin) · \(HabitRow.date(run.ranMs)) · \(run.calls.formatted()) \(unit)"
    }

    static func completedSummary(_ run: BNHabitRun) -> String {
        "\(summary(run)) · Completed"
    }

    @ViewBuilder private var actions: some View {
        if row.project != nil {
            Button(action: runNow) {
                Label("Run now", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("habits.run")
        }
        if canChangeSchedule {
            Button(action: changeSchedule) {
                Label(row.paused ? "Resume" : "Pause", systemImage: row.paused ? "play" : "pause")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("\(row.paused ? "Resume" : "Pause") \(row.name)")
            .accessibilityIdentifier(row.paused ? "habits.detail.resume" : "habits.detail.pause")
        }
    }

    var canChangeSchedule: Bool { !row.paused || row.project != nil }

    func changeSchedule() {
        guard canChangeSchedule else { return }
        action(row.paused ? .resume(row.id) : .pause(row.id))
    }

    func runNow() {
        guard row.project != nil else { return }
        action(.runNow(row.id))
    }

    var upcomingMessage: String? {
        if row.paused { return "Paused" }
        guard row.project != nil, row.slots.contains(where: { $0 > checked }) else { return "Nothing coming" }
        return nil
    }

    func slotAction(_ at: UInt64) -> BNChangeHabit.OneOf_Action? {
        guard row.project != nil, at > checked, row.slots.contains(at) else { return nil }
        var slot = BNHabitSlot()
        slot.habitID = row.id
        slot.atMs = at
        return row.habit.skippedMs.contains(at) ? .restore(slot) : .skip(slot)
    }

    private static let relative: RelativeDateTimeFormatter = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        let formatter = RelativeDateTimeFormatter()
        formatter.calendar = calendar
        return formatter
    }()

    func slotStatus(_ at: UInt64) -> String {
        if row.habit.skippedMs.contains(at) { return "Skipped" }
        return Self.relativeTime(at, checked: checked)
    }

    static func relativeTime(_ at: UInt64, checked: UInt64) -> String {
        guard at > checked else { return "Pending" }
        return Self.relative.localizedString(for: Date(timeIntervalSince1970: Double(at) / 1_000),
                                             relativeTo: Date(timeIntervalSince1970: Double(checked) / 1_000))
    }

    private func time(_ at: UInt64) -> some View {
        let skipped = row.habit.skippedMs.contains(at)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: HabitRow.date(at)).strikethrough(skipped)
                Text(verbatim: slotStatus(at)).font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if let command = slotAction(at) {
                Button(skipped ? "Restore" : "Skip") { action(command) }
                    .accessibilityLabel("\(skipped ? "Restore" : "Skip") \(HabitRow.date(at))")
                    .accessibilityIdentifier("habits.\(skipped ? "restore" : "skip").\(at)")
            }
        }
        .font(.callout)
    }

    private func report(_ run: BNHabitRun) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(run.manual ? "Manual report" : "Weekly report").fontWeight(.medium)
            Text(verbatim: "Completed · \(HabitRow.date(run.ranMs))").font(.caption)
            Text(verbatim: "\(HabitRow.date(run.fromMs)) – \(HabitRow.date(run.toMs))")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Workspaces", value: run.workspaces.formatted())
            LabeledContent("Active chats", value: run.chats.formatted())
            LabeledContent("Turns", value: run.turns.formatted())
            LabeledContent("Failed turns", value: run.failedTurns.formatted())
            LabeledContent("Tool calls", value: run.calls.formatted())
            LabeledContent("Failed calls", value: run.failedCalls.formatted())
        }
        .monospacedDigit()
        .padding(10)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: Self.completedSummary(run)))
        .accessibilityIdentifier("habits.report")
    }
}
