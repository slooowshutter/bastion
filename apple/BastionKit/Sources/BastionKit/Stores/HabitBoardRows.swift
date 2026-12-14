import Foundation

/// A display row keeps the exact project identity captured when the habit was created.
struct HabitRow: Identifiable {
    let habit: BNHabit
    let project: BNProject?
    var id: String { habit.task.habitID }
    var paused: Bool { habit.nextMs == 0 }
    var name: String { habit.task.name }
    var projectName: String { project?.name ?? habit.task.projectName }
    var slots: [UInt64] {
        guard !paused else { return [] }
        return (0..<Limits.habitUpcoming).compactMap { step in
            let (time, overflow) = habit.nextMs.addingReportingOverflow(UInt64(step) * Limits.habitWeekMs)
            return overflow || time > Int64.max ? nil : time
        }
    }

    var next: UInt64? {
        guard project != nil, let last = slots.last else { return nil }
        if let first = slots.first(where: { !habit.skippedMs.contains($0) }) { return first }
        let (following, overflow) = last.addingReportingOverflow(Limits.habitWeekMs)
        return overflow || following > Int64.max ? nil : following
    }

    var status: String {
        if paused { return "Paused" }
        if project == nil { return "Project unavailable" }
        guard let next else { return "No upcoming runs" }
        return HabitRow.date(next)
    }

    static func date(_ ms: UInt64) -> String {
        let when = Date(timeIntervalSince1970: Double(ms) / 1_000)
        return when.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: .gmt)) + " UTC"
    }
}

struct HabitRows {
    let choices: [BNProject]
    let sorted: [HabitRow]

    init(_ snapshot: BNHabitBook, projects: [BNProject]) {
        let grouped = Dictionary(grouping: projects, by: \.projectID)
        let available = projects.filter { project in
            !project.chief && BastionID.isValid(project.projectID)
                && grouped[project.projectID]?.count == 1 && project.createdMs > 0
                && project.createdMs <= Int64.max && !project.name.isEmpty
        }
        choices = available
        sorted = snapshot.habits.map { habit in
            let match = available.first { $0.projectID == habit.task.projectID && $0.createdMs == habit.task.projectCreatedMs }
            return HabitRow(habit: habit, project: match)
        }.sorted { ($0.next ?? .max) < ($1.next ?? .max) }
    }

    var total: String { "\(sorted.count(where: { !$0.paused })) / \(sorted.count)" }

    func position(_ id: String?, forward: Bool) -> String? {
        guard let i = sorted.firstIndex(where: { $0.id == id }) else { return sorted.first?.id }
        return sorted[min(sorted.count - 1, max(0, i + (forward ? 1 : -1)))].id
    }
}
