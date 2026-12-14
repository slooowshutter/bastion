import SwiftUI

struct HabitBoardDetail: View {
    let row: HabitRow
    let checked: UInt64
    let action: (BNChangeHabit.OneOf_Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: row.name).font(.headline)
            Text(verbatim: "Monday at 06:00 UTC · \(row.projectName)").foregroundStyle(.secondary)
            if row.project == nil {
                Text("The original project is unavailable. You can still read past reports.")
            }
            if !row.habit.task.note.isEmpty {
                DisclosureGroup("Your note") {
                    Text(verbatim: row.habit.task.note).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if row.project != nil {
                Button { action(.runNow(row.id)) } label: {
                    Label("Run now", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("habits.run")
            }
            Text("Each report counts the preceding week of activity saved on this Mac. A manual run keeps the schedule unchanged.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("Last runs").font(.headline)
            if let latest = row.habit.history.first {
                report(latest)
                ForEach(row.habit.history.indices.dropFirst(), id: \.self) { index in
                    let run = row.habit.history[index]
                    DisclosureGroup(HabitRow.date(run.ranMs)) { report(run) }
                }
            } else {
                Text("No reports yet.").foregroundStyle(.secondary)
            }
            if !row.paused && row.project != nil {
                Divider()
                Text("Upcoming").font(.headline)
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

    private func time(_ at: UInt64) -> some View {
        let skipped = row.habit.skippedMs.contains(at)
        return HStack {
            Text(verbatim: HabitRow.date(at)).strikethrough(skipped)
            Spacer()
            if at > checked {
                Button(skipped ? "Restore" : "Skip") {
                    var slot = BNHabitSlot()
                    slot.habitID = row.id
                    slot.atMs = at
                    action(skipped ? .restore(slot) : .skip(slot))
                }
                .accessibilityLabel("\(skipped ? "Restore" : "Skip") \(HabitRow.date(at))")
                .accessibilityIdentifier("habits.\(skipped ? "restore" : "skip").\(at)")
            } else {
                Text(skipped ? "Skipped" : "Pending").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    private func report(_ run: BNHabitRun) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(run.manual ? "Manual report" : "Weekly report").fontWeight(.medium)
            Text(verbatim: HabitRow.date(run.ranMs)).font(.caption)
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
        .accessibilityIdentifier("habits.report")
    }
}
